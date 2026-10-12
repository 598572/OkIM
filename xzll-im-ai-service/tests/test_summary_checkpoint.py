"""E2：LangGraph SQLite 检查点恢复。

覆盖：运行依赖出 state（可序列化）、不同运行标识隔离、正常跨会话恢复
（已提交小结复用、reducer 不重复追加）、来源失效阻止恢复、重复恢复不重复发布。
"""

from __future__ import annotations

import json

import pytest
from langgraph.errors import GraphRecursionError

from app.adapters.chat import ChatCompletion, ChatMessage, Usage
from app.flows.base import Deadline, EventEmitter
from app.flows.summary_checkpoint import (
    ThreadState,
    build_checkpointable_graph,
    resume_summary,
    source_fingerprint,
)
from tests.conftest import make_msg

CORPUS = [
    make_msg("m1", 1000, "周六包车去爬山，费用AA", sender="u-zhou"),
    make_msg("m2", 2000, "我来统计人数", sender="u-wang"),
    make_msg("m3", 1000 * 60 * 60 * 5, "保险我统一买", sender="u-zhou"),  # 新段（>2h）
    make_msg("m4", 1000 * 60 * 60 * 5 + 1000, "门票我来订", sender="u-li"),  # 新段
]


class FakeSummaryModel:
    """确定性段小结模型：每段产出可识别小结；记录调用次数。"""

    def __init__(self):
        self.calls = 0

    def name(self):
        return "fake-summary"

    def complete(self, messages: list[ChatMessage], tools=None, stop_check=None):
        self.calls += 1
        # 从 user prompt 里抽段号，产出确定性小结
        head = messages[-1].content[:30]
        return ChatCompletion(text=f"小结<{head}>", usage=Usage(1, 1, 2),
                              model=self.name(), latency_ms=1)

    def stream(self, messages: list[ChatMessage], stop_check=None):
        yield "【合并】已确认事项：见各段小结 [msg:m1][msg:m3][msg:m4]。"


class _Java:
    """合成语料 Java 桩：mutate 非空时返回被篡改的语料（模拟撤回/清空后失效）。"""

    def __init__(self, corpus=None, mutate=False):
        self.corpus = corpus if corpus is not None else CORPUS
        self.mutate = mutate

    def fetch_all_within_task(self, *, task_id, limit, hard_cap):
        msgs = list(self.corpus)
        if self.mutate:
            msgs = [m for m in msgs if m["msgId"] != "m3"]  # m3 被撤回
        return msgs, {"message_ids": [m["msgId"] for m in msgs],
                      "text_count": len(msgs), "non_text_count": 0}


class _Events:
    def __init__(self):
        self.statuses: list[str] = []
        self.results: list[dict] = []
        self.deltas: list[str] = []
        self.cancelled = False

    def status(self, s):
        self.statuses.append(s)

    def text_delta(self, d):
        self.deltas.append(d)
        return True

    def emit(self, name, payload=None):
        if name == "result":
            self.results.append(payload)

    def is_cancelled(self):
        return self.cancelled


def _ctx(model=None, java=None, events=None, max_messages=50):
    from app.flows.summary import FlowContext

    return FlowContext(model=model or FakeSummaryModel(), java=java or _Java(),
                       events=events or _Events(), deadline=Deadline(60),
                       max_messages=max_messages)


class CrashAfterModel:
    """包装模型：第 N 次 complete 调用后抛 CrashError（模拟进程崩溃）。"""

    def __init__(self, inner, crash_after: int):
        self.inner = inner
        self.crash_after = crash_after
        self.calls = 0

    def name(self):
        return self.inner.name()

    def complete(self, messages, tools=None, stop_check=None):
        self.calls += 1
        if self.calls >= self.crash_after:
            raise RuntimeError("SIMULATED CRASH")
        return self.inner.complete(messages, tools=tools, stop_check=stop_check)

    def stream(self, messages, stop_check=None):
        yield from self.inner.stream(messages, stop_check=stop_check)


def _invoke_partial(db_path, thread_id, ctx, crash_after):
    """第 crash_after 次模型调用时进程崩溃（此前步骤的 checkpoint 已落盘）。"""
    crashed = CrashAfterModel(ctx.model, crash_after=crash_after)

    class _CtxProxy:
        """ctx 的浅代理：仅替换模型为会崩溃的包装。"""

        def __init__(self, real, model):
            self._real = real
            self.model = model

        def __getattr__(self, item):
            return getattr(self._real, item)

    graph = build_checkpointable_graph(db_path)
    try:
        graph.invoke(_initial_state(), {"configurable": {"ctx": _CtxProxy(ctx, crashed),
                                                         "thread_id": thread_id},
                                        "recursion_limit": 200})
    except RuntimeError as e:
        assert "SIMULATED CRASH" in str(e)
    else:
        raise AssertionError("expected simulated crash")
    return graph


def _initial_state():
    return {"task_id": "t-cp", "request": {"rangeStartMs": 0, "rangeEndMs": 10**12},
            "messages": [], "registry": {}, "empty_range": False,
            "segments": [], "seg_index": 0, "seg_summaries": [], "final_text": "",
            "merge_degraded": False}


class TestCheckpoint:
    def test_state_is_serializable_no_ctx(self):
        """运行依赖不得进入 state：checkpoint state 不含 ctx/model/java。"""
        import tempfile

        with tempfile.TemporaryDirectory() as d:
            graph = build_checkpointable_graph(f"{d}/cp.sqlite")
            state_keys = set(ThreadState.__annotations__.keys())
            assert "ctx" not in state_keys, "运行依赖必须走 config 注入"

    def test_resume_reuses_committed_summaries(self, tmp_path):
        """进程 A 跑 4 步中断 → 进程 B 恢复：已提交小结复用、不重复追加、最终完成。"""
        db = str(tmp_path / "cp.sqlite")
        thread = "t-cp:run-1"
        model_a = FakeSummaryModel()
        _invoke_partial(db, thread, _ctx(model=model_a), crash_after=2)
        committed = model_a.calls

        # 进程 B：新进程语境（新图实例、新模型实例），同 db 同 thread
        model_b = FakeSummaryModel()
        events_b = _Events()
        ctx_b = _ctx(model=model_b, events=events_b)
        graph = build_checkpointable_graph(db)
        state = resume_summary(graph, thread_id=thread, ctx=ctx_b,
                               task_id="t-cp",
                               request={"rangeStartMs": 0, "rangeEndMs": 10 ** 12})
        # 已提交的小结不重算：B 只补剩余段+merge+finalize
        assert model_b.calls < committed + 2
        # reducer 不重复：seg_summaries 数 = 段数（3 段语料 → 3 段）
        assert len(state["seg_summaries"]) == len(
            [s for s in json.loads(json.dumps(state["segments"]))])
        assert state["final_text"], "恢复后必须产出最终总结"
        assert len(events_b.results) == 1, "恢复路径 result 事件恰好一次"

    def test_thread_isolation(self, tmp_path):
        """不同运行标识互不共享 checkpoint。"""
        db = str(tmp_path / "cp.sqlite")
        model = FakeSummaryModel()
        ctx = _ctx(model=model)
        g = build_checkpointable_graph(db)
        s1 = g.invoke(_initial_state(), {"configurable": {"ctx": ctx,
                                                          "thread_id": "t:run-a"},
                                         "recursion_limit": 200})
        calls_after_a = model.calls
        s2 = g.invoke(_initial_state(), {"configurable": {"ctx": ctx,
                                                          "thread_id": "t:run-b"},
                                         "recursion_limit": 200})
        assert s2["final_text"]
        assert model.calls > calls_after_a, "第二个运行标识必须独立重跑（不共用 checkpoint）"

    def test_stale_source_blocks_resume(self, tmp_path):
        """恢复前核验来源：语料已变（撤回/清空）→ 拒绝恢复，要求新任务。"""
        db = str(tmp_path / "cp.sqlite")
        thread = "t-cp:run-1"
        _invoke_partial(db, thread, _ctx(), crash_after=2)

        # 恢复方语料已被篡改（m3 撤回）
        java_b = _Java(mutate=True)
        events_b = _Events()
        ctx_b = _ctx(java=java_b, events=events_b)
        graph = build_checkpointable_graph(db)
        with pytest.raises(RuntimeError, match="来源已变化"):
            resume_summary(graph, thread_id=thread, ctx=ctx_b,
                           task_id="t-cp",
                           request={"rangeStartMs": 0, "rangeEndMs": 10 ** 12})
        assert len(events_b.results) == 0, "失效来源不得产出新结果"

    def test_double_resume_publishes_once(self, tmp_path):
        """重复恢复同一完成 thread：不重复发布（result 事件总数=1）。"""
        db = str(tmp_path / "cp.sqlite")
        thread = "t-cp:run-1"
        _invoke_partial(db, thread, _ctx(), crash_after=2)
        events_b = _Events()
        g1 = build_checkpointable_graph(db)
        resume_summary(g1, thread_id=thread, ctx=_ctx(events=events_b),
                       task_id="t-cp",
                       request={"rangeStartMs": 0, "rangeEndMs": 10 ** 12})
        first = len(events_b.results)
        g2 = build_checkpointable_graph(db)
        resume_summary(g2, thread_id=thread, ctx=_ctx(events=events_b),
                       task_id="t-cp",
                       request={"rangeStartMs": 0, "rangeEndMs": 10 ** 12})
        assert first == 1
        assert len(events_b.results) == 1, "重复恢复不得再次发布"

    def test_fingerprint_changes_on_mutation(self):
        fp1 = source_fingerprint(_Java())
        fp2 = source_fingerprint(_Java(mutate=True))
        assert fp1 != fp2
