"""E3：qa 流程探针——真实步骤留痕、零工具显式记录、内容不泄漏。"""

from __future__ import annotations

import json

from app.adapters.chat import FakeChatModel, ChatCompletion
from app.observability.trace import ListSink, Tracer
from app.flows.base import FlowError
from app.flows.qa import QaContext, run_qa_flow
from tests.test_native_tools import (
    _Events, _RecordingJava, _completion, _ctx, _tool_call,
)


def _traced_ctx(model, java, sink):
    events = _Events()
    base = _ctx(model, java, events)
    base.tracer = Tracer(task_id="t-1", run_id="r-1", attempt=0, sink=sink)
    return base


def test_qa_flow_spans_record_steps_and_zero_tool():
    sink = ListSink()
    model = FakeChatModel(script=[_completion("预算按 120 元")])
    ctx = _traced_ctx(model, _RecordingJava(), sink)
    run_qa_flow(task_id="t-1", request={"question": "预算多少"}, ctx=ctx)
    names = [s["name"] for s in sink.spans]
    assert "retrieve" in names, "检索步骤须留痕"
    assert "context_assembly" in names, "上下文组装须留痕"
    assert "model_round" in names or any(
        e["name"] == "model_call" for e in sink.events), "模型调用须留痕"
    skipped = [s for s in sink.spans if s["name"] == "tool_exec"]
    assert skipped and skipped[0]["status"] == "skipped", "零工具须显式记 skipped"
    assert "finalize" in [e["name"] for e in sink.events]


def test_qa_flow_tool_round_records_call_ids_no_content():
    sink = ListSink()
    java = _RecordingJava(search_hits=[
        {"msgId": "7002", "msgContent": "人均预算120元的机密内容XYZ", "msgCreateTime": 2}])
    model = FakeChatModel(script=[
        _completion(tool_calls=[_tool_call("c-1")]),
        _completion("人均预算 120 [msg:7002]"),
    ])
    ctx = _traced_ctx(model, java, sink)
    result = run_qa_flow(task_id="t-1", request={"question": "预算多少"}, ctx=ctx)
    tool_spans = [s for s in sink.spans if s["name"] == "tool_exec"]
    assert tool_spans and tool_spans[0]["status"] == "ok"
    assert tool_spans[0]["attrs"].get("call_id") == "c-1"
    assert tool_spans[0]["attrs"].get("result_count", 0) >= 1
    line = json.dumps(sink.dump(), ensure_ascii=False)
    assert "机密内容XYZ" not in line, "工具结果正文不得进入默认轨迹"
    assert "120" in result["answer"]


def test_qa_flow_records_failure_status():
    sink = ListSink()

    class BoomModel:
        def name(self):
            return "boom"

        def complete(self, messages, tools=None, stop_check=None):
            raise RuntimeError("model exploded")

    ctx = _traced_ctx(BoomModel(), _RecordingJava(), sink)
    try:
        run_qa_flow(task_id="t-1", request={"question": "预算"}, ctx=ctx)
        raised = False
    except Exception:
        raised = True
    assert raised
    finalized = [e for e in sink.events if e["name"] == "finalize"]
    assert finalized and finalized[0]["attrs"]["status"] == "error", "失败轨迹须留痕"
