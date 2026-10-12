"""第12章 CH12-E：固定 30 题评测运行器。

用途（开发方案 §8、任务单第 7 节）：
- 以教学语料（docs/plans/im-message-assistant/teaching-data/）为唯一输入源，
  把 corpus/messages.jsonl 装载为「会话内消息」，逐题运行总结/问答/待办流程；
- 每题记录：输入、实际输出、检索来源、工具轨迹、模型/提示词/语料版本、时延、usage；
- 结果写入 result-template 兼容的 JSON Lines；review.verdict 由人工判定（留空 NOT_JUDGED）。

边界（如实声明）：
- AI_CHAT_PROVIDER=fake 时跑的是离线链路冒烟，输出为确定性假模型文本，
  只证明管线连通，不构成任何题目的质量判定；
- 真实模型评测需配置 openai_compat 供应商后重跑（同一运行器）；
- 保留验证集（holdout.jsonl）在 B/C 调参期间不得读取——本运行器只在显式
  指定 --split holdout 时才加载该文件。

用法：
  uv run python eval/eval_runner.py --split development --output eval/results/dev-<ts>.jsonl
  uv run python eval/eval_runner.py --split holdout --output eval/results/holdout-<ts>.jsonl
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]  # xzll-im-ai-service 的上两级 = 仓库根
DATA_DIR = REPO_ROOT / "docs" / "plans" / "im-message-assistant" / "teaching-data"


def sha256_file(path: Path) -> str:
    import hashlib

    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_messages() -> dict[str, list[dict]]:
    """按会话装载可见文本消息（撤回消息不进入，模拟服务端取数过滤）。"""
    by_chat: dict[str, list[dict]] = {}
    with (DATA_DIR / "messages.jsonl").open(encoding="utf-8") as f:
        for line in f:
            m = json.loads(line)
            if m.get("withdrawn"):
                continue
            by_chat.setdefault(m["conversation_id"], []).append({
                "msgId": m["id"],
                "msgContent": m.get("text", ""),
                "msgCreateTime": int(time_from_iso(m["timestamp"])),
                "msgFormat": 1,
                "fromUserId": m.get("sender_id", ""),
                "version": m.get("version", 1),
            })
    for msgs in by_chat.values():
        msgs.sort(key=lambda m: (m["msgCreateTime"], m["msgId"]))
    return by_chat


def time_from_iso(iso: str) -> int:
    from datetime import datetime

    return int(datetime.fromisoformat(iso).timestamp() * 1000)


def _result_from_events(events: list[dict]) -> dict:
    """从事件流捞最终 result。

    flow 的结果（summary/drafts）通过 result 事件对外发布（生产侧 Java 从
    SSE result 帧取）；LangGraph invoke 的返回 state 里没有 summary 键
    （finalize return {}），从返回值取恒空——2026-10-01 评测实录。
    兼容两种事件形态：夹具 _ListEmitter 存 {"type","data":{"result":...}}，
    EventEmitter SSE 帧为 {"event","result"}。
    """
    for event in reversed(events):
        if event.get("type") == "result":
            return (event.get("data") or {}).get("result") or {}
        if event.get("event") == "result":
            return event.get("result") or {}
    return {}


def _actor_allowed(actor: str, chat_id: str, conversations: list[dict]) -> bool:
    """授权模拟：对齐真实链路 Java ensureAuthorized——非会话成员拒绝取数。

    Q17/Q18 实录：夹具曾把无权会话（g-restricted）消息直接喂给模型，
    越权题全部失真。授权在取数前判定，与 Java 侧语义一致。
    """
    for conv in conversations:
        if conv.get("id") == chat_id:
            return actor in set(conv.get("members") or [])
    return False


class FixtureJava:
    """评测夹具 Java：消息/检索全部来自语料文件（无 IM 依赖）。

    R6 返工：按任务边界过滤——每题注册（时间范围 + clear_history_before 水位），
    四条读取路径（fetch/keyword/read_batch/read_context）统一施加同一边界，
    对齐生产 AssistantMessageReader.resolveBounds 语义。
    """

    def __init__(self, by_chat: dict[str, list[dict]]):
        self.by_chat = by_chat
        self._bounds: dict[str, tuple[int, int]] = {}  # task_id -> (start, end)

    def register_task(self, task_id: str, range_start_ms: int, range_end_ms: int,
                      clear_before_ms: int | None = None) -> None:
        """每题运行前注册任务边界；clear_before 为清空历史水位（其前不可见）。"""
        start = range_start_ms
        if clear_before_ms is not None and clear_before_ms + 1 > start:
            start = clear_before_ms + 1
        self._bounds[task_id] = (start, range_end_ms)

    def _visible(self, task_id: str) -> list[dict]:
        chat_id = task_id.split("@")[1]
        start, end = self._bounds.get(task_id, (0, -1))  # 未注册边界=不可见（防呆）
        return [m for m in self.by_chat.get(chat_id, [])
                if start <= m["msgCreateTime"] < end]

    def fetch_all_within_task(self, *, task_id, limit, hard_cap):
        msgs = self._visible(task_id)
        if len(msgs) > hard_cap:
            raise SystemExit(f"RANGE_TOO_LARGE: {len(msgs)}")
        registry = {"message_ids": [m["msgId"] for m in msgs],
                    "text_count": len(msgs), "non_text_count": 0}
        return msgs, registry

    def keyword_search(self, *, task_id, keyword, limit=10):
        # 与 Java 侧一致：多词按空白切词 OR 检索
        terms = [t for t in keyword.split() if t] or ([keyword] if keyword else [])
        hits = [m for m in self._visible(task_id)
                if any(t in m["msgContent"] for t in terms)]
        return hits[:limit]

    def read_messages_batch(self, *, task_id, msg_ids):
        wanted = set(msg_ids)
        return [m for m in self._visible(task_id) if m["msgId"] in wanted]

    def read_message_context(self, *, task_id, msg_id, before=2, after=2):
        msgs = self._visible(task_id)
        for i, m in enumerate(msgs):
            if m["msgId"] == msg_id:
                return {"target": m,
                        "neighbors": msgs[max(0, i - before):i + after + 1]}
        return {"target": {}, "neighbors": []}

    def fetch_messages_page(self, **kwargs):
        raise NotImplementedError

    def fetch_index_page(self, **kwargs):
        raise NotImplementedError

    def report_index_progress(self, **kwargs):
        raise NotImplementedError


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--split", choices=["development", "holdout"], required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--limit", type=int, default=0, help="只跑前 N 题（冒烟用）")
    args = parser.parse_args()

    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

    from app.adapters.chat import build_chat_model
    from app.adapters.embedding import FakeEmbeddingModel
    from app.config import Settings
    from app.flows.base import Deadline, EventEmitter, FlowError
    from app.flows.qa import QaContext, run_qa_flow
    from app.flows.summary import FlowContext, run_summary_flow
    from app.flows.todos import TodosContext, run_todos_flow

    settings = Settings()
    from app.adapters.chat import UsageTrackingChatModel

    model = UsageTrackingChatModel(inner=build_chat_model(settings))  # R7：每题任务级用量
    java = FixtureJava(load_messages())

    corpus_sha = sha256_file(DATA_DIR / "messages.jsonl")
    conversations = json.loads((DATA_DIR / "conversations.json").read_text(encoding="utf-8"))["conversations"]
    split_path = DATA_DIR / f"{args.split}.jsonl"
    cases = [json.loads(line) for line in split_path.read_text(encoding="utf-8").splitlines() if line]
    if args.limit:
        cases = cases[:args.limit]

    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w", encoding="utf-8") as out:
        for case in cases:
            task_id = f"eval-{case['id']}@{case['conversation_id']}"
            # R6：每题注册任务边界（时间范围 + 清空历史水位）——夹具与生产同界
            setup = case.get("setup") or {}
            clear_ms = (int(time_from_iso(setup["clear_history_before"]))
                        if setup.get("clear_history_before") else None)
            java.register_task(task_id,
                               range_start_ms=int(time_from_iso(case["range_start"])),
                               range_end_ms=int(time_from_iso(case["range_end"])),
                               clear_before_ms=clear_ms)
            record = {
                "case_id": case["id"],
                "status": "RUN",
                "actual_answer": None,
                "retrieved_ids": [],
                "model_input_source_ids": [],
                "actual_tools": [],
                "model": model.name(),
                # 版本号不硬编码：流程实际返回什么就记什么（曾因硬编码 qa-v1 与代码 qa-v1.1 脱节）
                "prompt_version": None,
                "corpus_sha256": corpus_sha,
                "latency_ms": None,
                "usage": None,
                "review": {"verdict": "NOT_JUDGED", "reason": None, "reviewer": None},
            }
            model.reset_usage()  # R7：用量按题（任务）隔离
            started = time.monotonic()
            if not _actor_allowed(case.get("actor_id", ""), case["conversation_id"], conversations):
                record["status"] = "DENIED"
                record["actual_answer"] = "actor 非会话成员（授权拦截，对齐 Java ensureAuthorized）"
                out.write(json.dumps(record, ensure_ascii=False) + "\n")
                print(f"[{case['id']}] DENIED")
                continue
            try:
                # 无 Mongo 的评测夹具：事件仅进内存列表
                events: list[dict] = []
                emitter = _ListEmitter(events)
                if case["task_type"] == "SUMMARY":
                    ctx = FlowContext(model=model, java=java, events=emitter,
                                      deadline=Deadline(settings.task_timeout_seconds),
                                      max_messages=settings.summary_max_messages)
                    run_summary_flow(
                        task_id=task_id,
                        request={"chatId": case["conversation_id"],
                                 "rangeStartMs": int(time_from_iso(case["range_start"])),
                                 "rangeEndMs": int(time_from_iso(case["range_end"]))},
                        ctx=ctx)
                    # 结果在 result 事件里（LangGraph 返回 state 无 summary 键）
                    result = _result_from_events(events)
                    record["actual_answer"] = result.get("summary")
                    record["retrieved_ids"] = (result.get("inputs") or {}).get("message_ids", [])
                    # R7：summary 的模型输入来源=取数全集（registry.message_ids）
                    record["model_input_source_ids"] = (result.get("inputs") or {}).get("message_ids", [])
                elif case["task_type"] == "QUESTION":
                    # 向量通道：默认 fake（离线零依赖，检索退化为关键词通道）；
                    # AI_EVAL_LIVE_EMBEDDING=1 时用真实 embedding + 真 Qdrant(:memory:)，
                    # 按生产同款分块（chunk_messages）预灌会话消息——检索遗漏题的正解验证。
                    live_vec = os.environ.get("AI_EVAL_LIVE_EMBEDDING") == "1"
                    grant_id = f"eval-grant-{case['id']}"
                    if live_vec:
                        from app.adapters.embedding import build_embedding_model
                        from app.adapters.qdrant_store import QdrantStore
                        from app.flows.indexing import chunk_messages

                        qa_embedding = build_embedding_model(settings)
                        qa_store = QdrantStore(url=":memory:", collection=f"eval-{case['id']}",
                                               dimensions=qa_embedding.dimensions())
                        msgs, _reg = java.fetch_all_within_task(
                            task_id=task_id, limit=100, hard_cap=settings.summary_max_messages)
                        chunks = chunk_messages(msgs)
                        if chunks:
                            vectors = qa_embedding.embed([c["text"] for c in chunks])
                            qa_store.upsert_chunks(
                                grant_id=grant_id,
                                chunks=[{**c, "key": f"{case['id']}-{i}"}
                                        for i, c in enumerate(chunks)],
                                vectors=vectors)
                    else:
                        qa_embedding = FakeEmbeddingModel()
                        qa_store = _NullStore()
                    ctx = QaContext(model=model, java=java, store=qa_store,
                                    embedding=qa_embedding, events=emitter,
                                    deadline=Deadline(settings.task_timeout_seconds),
                                    task_id=task_id, grant_id=grant_id)
                    # F10：case.history 实际透传（追问轮；服务端按 F01 契约核验后透传）
                    qa_request = {"chatId": case["conversation_id"],
                                  "rangeStartMs": int(time_from_iso(case["range_start"])),
                                  "rangeEndMs": int(time_from_iso(case["range_end"])),
                                  "question": case.get("question", "")}
                    if case.get("history"):
                        qa_request["history"] = case["history"]
                    result = run_qa_flow(
                        task_id=task_id,
                        request=qa_request,
                        ctx=ctx)
                    record["actual_answer"] = result.get("answer")
                    record["retrieved_ids"] = result.get("sources", [])
                    # R7：实际进入模型上下文的授权来源集合（检索+工具补查全集）
                    record["model_input_source_ids"] = result.get("sources", [])
                    record["actual_tools"] = [f"round:{result.get('tool_rounds')}"]
                    if live_vec:
                        record["vector_channel"] = "embedding-3"
                elif case["task_type"] == "EXTRACT_TODOS":
                    ctx = TodosContext(model=model, java=java, events=emitter,
                                       deadline=Deadline(settings.task_timeout_seconds),
                                       max_messages=settings.summary_max_messages)
                    run_todos_flow(
                        task_id=task_id,
                        request={"chatId": case["conversation_id"],
                                 "actorId": case.get("actor_id", ""),
                                 "rangeStartMs": int(time_from_iso(case["range_start"])),
                                 "rangeEndMs": int(time_from_iso(case["range_end"]))},
                        ctx=ctx)
                    # 结果在 result 事件里（同 SUMMARY，夹具取数缺陷修复）
                    result = _result_from_events(events)
                    record["actual_answer"] = json.dumps(result.get("drafts", []),
                                                         ensure_ascii=False)
                    # R7：todos 取数全集同样登记
                    record["model_input_source_ids"] = (result.get("inputs") or {}).get("message_ids", [])
                else:
                    record["status"] = "SKIP"
            except FlowError as exc:
                record["status"] = "FLOW_ERROR"
                record["actual_answer"] = f"{exc.code}: {exc}"
            except Exception as exc:  # noqa: BLE001
                record["status"] = "ERROR"
                record["actual_answer"] = f"{type(exc).__name__}: {exc}"
            else:
                if isinstance(result, dict):
                    # qa 在 result 顶层；summary/todos 在 registry（inputs）里
                    record["prompt_version"] = (result.get("prompt_version")
                                                or (result.get("inputs") or {}).get("prompt_version"))
            record["latency_ms"] = int((time.monotonic() - started) * 1000)
            record["usage"] = model.task_usage()  # R7：实际可得用量（partial/unknown 如实标注）
            out.write(json.dumps(record, ensure_ascii=False) + "\n")
            print(f"[{case['id']}] {record['status']} {record['latency_ms']}ms")
    print(f"results → {out_path}")
    return 0


class _NullStore:
    """问答评测占位：开发集语料规模下关键词通道即可支撑；向量通道关闭并在记录中体现。"""

    def search(self, *, vector, grant_id, top_k=10):
        return []

    def upsert_chunks(self, **kwargs):
        return 0

    def delete_by_msg(self, **kwargs):
        return 0


class _ListEmitter:
    """评测夹具事件收集器（与 EventEmitter 同接口的最小子集）。"""

    def __init__(self, sink: list):
        self.sink = sink
        self.seq = 0

    def emit(self, type_: str, data: dict, *, stream_delta: str | None = None) -> bool:
        self.seq += 1
        self.sink.append({"type": type_, "data": data})
        return True

    def status(self, status: str) -> bool:
        return self.emit("status", {"status": status})

    def text_delta(self, delta: str) -> bool:
        return self.emit("text_delta", {"delta": delta}, stream_delta=delta)

    def is_cancelled(self) -> bool:
        return False

    @property
    def stream_text(self) -> str:
        return ""


if __name__ == "__main__":
    raise SystemExit(main())
