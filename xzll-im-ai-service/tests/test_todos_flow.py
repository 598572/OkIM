"""C 批测试：待办候选提取（JSON 解析、"我"归属、无期限不补写、空范围）。"""

from __future__ import annotations

import pytest

from app.adapters.chat import ChatMessage, ChatModel, ChatCompletion, Usage
from app.flows.base import Deadline, EventEmitter, FlowError
from app.flows.todos import draft_id, parse_drafts, run_todos_flow
from tests.conftest import FakeJavaClient, make_msg
from app.flows.todos import TodosContext


class JsonModel:
    """返回固定 JSON 的桩模型。"""

    def __init__(self, text: str):
        self.text = text

    def name(self) -> str:
        return "json-stub"

    def complete(self, messages: list[ChatMessage], tools=None, stop_check=None) -> ChatCompletion:
        return ChatCompletion(text=self.text, usage=Usage(1, 1, 2),
                              model="json-stub", latency_ms=1)

    def stream(self, messages: list[ChatMessage]):
        yield self.text


VALID_JSON = """[
  {"item": "小李向张三询价包车", "owner_evidence": "我在9月24日18点前问到包车价格",
   "deadline": "2026-09-24T18:00:00+08:00", "evidence_msg_id": "out-05"},
  {"item": "小李帮小周订车", "owner_evidence": null, "deadline": null,
   "evidence_msg_id": "out-08"}
]"""


def build_ctx(repo, task_id, model) -> TodosContext:
    job = repo.get(task_id)
    events = EventEmitter(repo, task_id, job["lease"]["owner"], job["generation"],
                          is_cancelled=lambda: repo.check_cancelled(task_id))
    return TodosContext(model=model, java=FakeJavaClient([
        make_msg("out-05", 1000, "我在9月24日18点前问到包车价格", sender="u-li"),
        make_msg("out-08", 2000, "人数明天确认，再麻烦小李订车", sender="u-zhou"),
    ]), events=events, deadline=Deadline(30), max_messages=500)


def _submit(repo, task_id="t-todo"):
    repo.submit(task_id=task_id, task_type="EXTRACT_TODOS", mode="PERSONAL",
                request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100,
                         "actorId": "u-li"})
    return repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)


class TestParse:
    def test_parse_valid_array(self):
        drafts = parse_drafts(VALID_JSON)
        assert len(drafts) == 2
        assert drafts[0]["item"] == "小李向张三询价包车"
        assert drafts[0]["evidence_msg_id"] == "out-05"
        assert drafts[1]["owner_evidence"] is None  # 没有明确负责人不补写
        assert drafts[1]["deadline"] is None

    def test_parse_garbage_returns_empty(self):
        assert parse_drafts("模型胡言乱语") == []
        assert parse_drafts("[broken") == []

    def test_draft_id_stable(self):
        assert draft_id("买票", "m1") == draft_id("买票", "m1")
        assert draft_id("买票", "m1") != draft_id("买票", "m2")


class TestFlow:
    def test_extract_with_json_model(self, repo):
        _submit(repo)
        ctx = build_ctx(repo, "t-todo", JsonModel(VALID_JSON))
        result = run_todos_flow(task_id="t-todo",
                                request={"actorId": "u-li"}, ctx=ctx)
        assert result["empty"] is False
        assert len(result["drafts"]) == 2
        assert result["drafts"][0]["draft_id"] == draft_id("小李向张三询价包车", "out-05")
        assert result["inputs"]["text_count"] == 2

    def test_empty_range(self, repo):
        _submit(repo)
        ctx = build_ctx(repo, "t-todo", JsonModel(VALID_JSON))
        ctx.java = FakeJavaClient([])
        result = run_todos_flow(task_id="t-todo", request={}, ctx=ctx)
        assert result["empty"] is True
        assert result["drafts"] == []


class TestDeadlineYearRetention:
    """round-4 撤销"deadline 与来源同年"兜底后的两个正向守护场景：

    来源年份不得改写/删除原文明示的期限——跨年期限是合法候选。
    """

    def test_explicit_cross_year_deadline_kept(self, repo):
        # 2026-12-31 的消息约定 2027-01-02 交付：跨年期限原样保留
        _submit(repo)
        model = JsonModel("""[
          {"item": "提交压测报告", "owner_evidence": "我明天十点前交压测报告",
           "deadline": "2027-01-02T10:00:00+08:00", "evidence_msg_id": "out-05"}
        ]""")
        ctx = build_ctx(repo, "t-todo", model)
        ctx.java = FakeJavaClient([
            make_msg("out-05", 1793500000000, "2026-12-31 定了：2027-01-02 十点前交报告",
                     sender="u-zhou"),
        ])
        result = run_todos_flow(task_id="t-todo", request={"actorId": "u-zhou"}, ctx=ctx)
        assert result["drafts"][0]["deadline"] == "2027-01-02T10:00:00+08:00"

    def test_year_boundary_utc_vs_local_deadline_kept(self, repo):
        # UTC/本地年初跨年（2026-12-31 23:00+08 消息，期限 2027-01-01 09:00+08，
        # UTC 时刻仍落在 2026-12-31）：无论运行容器时区，年份都不被改写
        _submit(repo)
        model = JsonModel("""[
          {"item": "发开版公告", "owner_evidence": "我跨年当天早上发公告",
           "deadline": "2027-01-01T09:00:00+08:00", "evidence_msg_id": "out-05"}
        ]""")
        ctx = build_ctx(repo, "t-todo", model)
        ctx.java = FakeJavaClient([
            make_msg("out-05", 1793574000000, "公告跨年当天早上发", sender="u-zhou"),
        ])
        result = run_todos_flow(task_id="t-todo", request={"actorId": "u-zhou"}, ctx=ctx)
        assert result["drafts"][0]["deadline"] == "2027-01-01T09:00:00+08:00"
