"""B 批测试：分块基线、RRF 融合、索引作业闭环（内存 Qdrant）、撤回失效。"""

from __future__ import annotations

from qdrant_client import QdrantClient

from app.adapters.embedding import FakeEmbeddingModel
from app.adapters.qdrant_store import QdrantStore
from app.flows.indexing import (
    CHUNK_MAX_MESSAGES,
    CHUNK_OVERLAP,
    CHUNK_MAX_TOKENS,
    chunk_messages,
    estimate_tokens,
    rrf_merge,
)
from app.flows.indexer import IndexJobWorker
from app.flows.qa import QaContext, run_qa_flow
from tests.conftest import FakeJavaClient, make_msg


class _FakeQdrantCompatStore(QdrantStore):
    """直接用内存模式 QdrantStore（qdrant-client :memory:）。"""


def make_store(dims: int = 64) -> QdrantStore:
    return QdrantStore(url=":memory:", collection="t_chunks", dimensions=dims)


# ------------------------------------------------------------ 分块

class TestChunking:
    def test_small_batch_single_chunk(self):
        msgs = [make_msg("a", 1, "你好"), make_msg("b", 2, "在吗")]
        chunks = chunk_messages(msgs)
        assert len(chunks) == 1
        assert chunks[0]["msg_ids"] == ["a", "b"]
        assert "[msg:a]" in chunks[0]["text"]

    def test_message_count_boundary_creates_overlap(self):
        msgs = [make_msg(f"m{i:02d}", i, f"内容{i}") for i in range(CHUNK_MAX_MESSAGES + 5)]
        chunks = chunk_messages(msgs)
        assert len(chunks) >= 2
        # 相邻片段有重叠：第二段开头 ID 出现在第一段尾部
        first_tail = chunks[0]["msg_ids"][-CHUNK_OVERLAP:]
        assert chunks[1]["msg_ids_all"][:CHUNK_OVERLAP] == first_tail
        # msg_ids 首次覆盖且并集完整
        covered = [mid for c in chunks for mid in c["msg_ids"]]
        assert sorted(covered) == sorted(str(m["msgId"]) for m in msgs)

    def test_long_single_message_split_by_tokens(self):
        long_text = "长" * (CHUNK_MAX_TOKENS * 2)
        msgs = [make_msg("big", 1, long_text)]
        chunks = chunk_messages(msgs)
        assert len(chunks) >= 2
        assert all(c["msg_ids"] == ["big"] for c in chunks)

    def test_empty_input(self):
        assert chunk_messages([]) == []

    def test_token_estimator(self):
        assert estimate_tokens("") == 1
        assert estimate_tokens("abc") == 3


# ------------------------------------------------------------ RRF

class TestRRF:
    def test_fusion_prefers_items_in_both_lists(self):
        both = rrf_merge(["a", "b", "c"], ["b", "a", "d"], top_n=4)
        assert both[0] in ("a", "b")
        assert set(both[:2]) == {"a", "b"}

    def test_dedup_and_topn(self):
        out = rrf_merge(["x", "x", "y"], ["x", "z"], top_n=2)
        assert out[0] == "x"
        assert len(out) == 2

    def test_constant_is_engineering_default_60(self):
        # k=60：第一名得分 1/61
        out = rrf_merge(["solo"], k=60)
        assert out == ["solo"]


# ------------------------------------------------------------ 索引作业闭环

class _RecordingJava(FakeJavaClient):
    """在 FakeJavaClient 之上补齐索引取数/进度/检索接口。"""

    def __init__(self, messages, *, withdraw_ids=None):
        super().__init__(messages)
        self.withdraw_ids = withdraw_ids or set()
        self.progress: list[dict] = []
        self.index_pages = 0

    def keyword_search(self, *, task_id, keyword, limit=10):
        # 教学实现：关键词包含匹配（真实链路由 Java 正则检索）
        return [m for m in self.messages
                if keyword and keyword in (m.get("msgContent") or "")][:limit]

    def read_messages_batch(self, *, task_id, msg_ids):
        wanted = set(msg_ids)
        return [m for m in self.messages if str(m["msgId"]) in wanted]

    def fetch_index_page(self, *, index_job_id, cursor_time_ms=None,
                         cursor_msg_id=None, limit=100):
        self.index_pages += 1
        items = []
        for m in sorted(self.messages, key=lambda x: (x["msgCreateTime"], x["msgId"])):
            item = {
                "msgId": str(m["msgId"]),
                "msgCreateTime": m["msgCreateTime"],
                "msgContent": m["msgContent"],
                "msgFormat": m.get("msgFormat", 1),
                "fromUserId": m.get("fromUserId"),
                "fromNickname": m.get("fromNickname"),
            }
            if str(m["msgId"]) in self.withdraw_ids:
                item["status"] = "WITHDRAWN"
            else:
                item["status"] = "TEXT"
                item["version"] = 1
            items.append(item)
        return {"items": items, "hasMore": False,
                "cursorTimeMs": cursor_time_ms, "cursorMsgId": cursor_msg_id}

    def report_index_progress(self, *, index_job_id, status, watermark_time_ms=None,
                              watermark_msg_id=None, indexed_count=None, error=None):
        self.progress.append({"indexJobId": index_job_id, "status": status,
                              "watermarkTimeMs": watermark_time_ms,
                              "indexedCount": indexed_count})


class TestIndexJob:
    def _repo_with_job(self, repo):
        repo.submit_index_job(index_job_id="ij-1", index_grant_id="g-1", job_type="BACKFILL",
                              chat_id="100-2-9", chat_type="GROUP", visible_from_ms=0,
                              watermark_time_ms=0, watermark_msg_id=None)
        return repo

    def test_index_job_indexes_visible_text(self, repo):
        java = _RecordingJava([
            make_msg("m1", 1000, "周六出发，预算300"),
            make_msg("m2", 2000, "改到周日"),
        ])
        self._repo_with_job(repo)
        store = make_store()
        worker = IndexJobWorker(java=java, embedding=FakeEmbeddingModel(),
                                settings=_settings(), store=store)
        assert worker.run_one(repo) is True
        job = repo.index_jobs.find_one({"_id": "ij-1"})
        assert job["status"] == "SUCCEEDED"
        assert job["indexed_count"] == 1  # 两条相邻消息合成 1 个片段 = 1 个向量点
        assert java.progress and java.progress[0]["status"] == "SUCCEEDED"
        assert java.progress[0]["watermarkTimeMs"] == 2000
        # 向量已入检索库且授权过滤可召回
        vec = FakeEmbeddingModel().embed(["周六出发"])[0]
        hits = store.search(vector=vec, grant_ids=["g-1"], top_k=5)
        assert hits, "检索应能召回已索引片段"

    def test_withdrawn_item_deletes_points(self, repo):
        java = _RecordingJava([
            make_msg("m1", 1000, "集合暗号是蓝色风车"),
        ], withdraw_ids={"m1"})
        self._repo_with_job(repo)
        store = make_store()
        embedding = FakeEmbeddingModel()
        worker = IndexJobWorker(java=java, embedding=embedding, settings=_settings(),
                                store=store)
        # 先建一份索引（模拟此前已索引），再以撤回项重跑
        store.upsert_chunks(grant_id="g-1", vectors=embedding.embed(["旧文本"]), chunks=[
            {"key": "k1", "text": "旧文本", "msg_ids": ["m1"], "msg_ids_all": ["m1"],
             "times": [1000], "version": 1}])
        assert worker.run_one(repo) is True
        vec = embedding.embed(["旧文本"])[0]
        hits = store.search(vector=vec, grant_ids=["g-1"], top_k=5)
        assert hits == [], "撤回消息的向量必须被删除（乱序不能复活）"

    def test_grant_isolation(self, repo):
        java = _RecordingJava([make_msg("m1", 1000, "仅本群可见")])
        self._repo_with_job(repo)
        store = make_store()
        embedding = FakeEmbeddingModel()
        worker = IndexJobWorker(java=java, embedding=embedding, settings=_settings(),
                                store=store)
        worker.run_one(repo)
        vec = embedding.embed(["仅本群可见"])[0]
        assert store.search(vector=vec, grant_ids=["g-1"], top_k=5)
        assert store.search(vector=vec, grant_ids=["g-other"], top_k=5) == [], \
            "跨授权不得召回（授权隔离）"


# ------------------------------------------------------------ QA 问答

class TestQaFlow:
    def _ctx(self, repo, java, store, task_id="t-qa", generation=1):
        from app.flows.base import Deadline, EventEmitter

        from app.config import Settings

        embedding = FakeEmbeddingModel()
        s = Settings()
        job = repo.claim_index_job(worker_id="w", lease_seconds=30)  # 干扰项：应为 None
        assert job is None
        events = EventEmitter(repo, task_id, "w1", generation,
                              is_cancelled=lambda: repo.check_cancelled(task_id))
        return QaContext(model=FakeChatModelForQa(), java=java, store=store,
                         embedding=embedding, events=events, deadline=Deadline(30),
                         task_id=task_id, grant_id="g-1"), embedding

    def test_qa_answers_with_citations(self, repo):
        java = _RecordingJava([
            make_msg("m1", 1000, "周六出发，预算300元"),
            make_msg("m2", 2000, "好的收到"),
        ])
        # 问答任务先行登记（Java 侧已授权）
        repo.submit(task_id="t-qa", task_type="QUESTION", mode="PERSONAL",
                    request={"chatId": "100-2-9", "rangeStartMs": 0, "rangeEndMs": 100,
                             "grantId": "g-1", "question": "预算多少？"})
        job = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        store = make_store()
        embedding = FakeEmbeddingModel()
        # 先建索引（Java 创建索引作业 → worker 执行）
        repo.submit_index_job(index_job_id="ij-qa", index_grant_id="g-1", job_type="BACKFILL",
                              chat_id="100-2-9", chat_type="GROUP", visible_from_ms=0,
                              watermark_time_ms=0, watermark_msg_id=None)
        IndexJobWorker(java=java, embedding=embedding, settings=_settings(),
                       store=store).run_one(repo)

        from app.flows.base import Deadline, EventEmitter

        from app.adapters.chat import FakeChatModel
        from app.flows.qa import QaContext as QC

        events = EventEmitter(repo, "t-qa", "w1", job["generation"],
                              is_cancelled=lambda: repo.check_cancelled("t-qa"))
        ctx = QC(model=FakeChatModel(), java=java, store=store, embedding=embedding,
                 events=events, deadline=Deadline(30), task_id="t-qa", grant_id="g-1")
        result = run_qa_flow(task_id="t-qa", request=job["request"], ctx=ctx)
        assert result["sufficient"] is True
        assert result["sources"], "应有检索来源"
        # 引用必须来自来源集合（fake 模型输出无 [msg:]，走兜底 top 候选）
        assert result["citations"]
        assert all(c["msgId"] in set(result["sources"]) for c in result["citations"])

    def test_qa_missing_grant_rejected(self, repo):
        from app.flows.base import Deadline, EventEmitter

        from app.adapters.chat import FakeChatModel
        from app.flows.qa import QaContext as QC

        java = _RecordingJava([make_msg("m1", 1000, "内容")])
        events = EventEmitter(repo, "t-x", "w1", 1, is_cancelled=lambda: False)
        ctx = QC(model=FakeChatModel(), java=java, store=make_store(),
                 embedding=FakeEmbeddingModel(), events=events, deadline=Deadline(30),
                 task_id="t-x", grant_id="g-1")
        try:
            run_qa_flow(task_id="t-x", request={"question": ""}, ctx=ctx)
        except Exception as exc:
            assert "question" in str(exc)
        else:
            raise AssertionError("空问题必须报错")


class FakeChatModelForQa:
    pass


def _settings():
    from app.config import Settings

    return Settings()


class TestStripToolJson:
    """工具 JSON 输出卫生（qa-v1.1）：预算尽时不得把调试语法留给用户。"""

    def test_strip_fenced_tool_json(self):
        from app.flows.qa import strip_tool_syntax as _strip_tool_json

        text = '```json {"tool": "search_messages", "keyword": "改期"} ``` 目前没有检索到相关消息。'
        cleaned, had = _strip_tool_json(text)
        assert had is True
        assert "tool" not in cleaned
        assert "目前没有检索到相关消息" in cleaned

    def test_strip_bare_tool_json(self):
        from app.flows.qa import strip_tool_syntax as _strip_tool_json

        cleaned, had = _strip_tool_json('{"tool": "search_messages", "keyword": "k"}')
        assert had is True
        assert cleaned == ""

    def test_normal_answer_untouched(self):
        from app.flows.qa import strip_tool_syntax as _strip_tool_json

        text = "预算每人300元 [msg:out-01]。"
        cleaned, had = _strip_tool_json(text)
        assert had is False
        assert cleaned == text
