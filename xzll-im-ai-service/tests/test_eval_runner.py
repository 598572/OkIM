"""eval_runner 的结果提取与授权判定测试（2026-10-01 部署联调发现的三缺陷）。

1. flow 的最终结果在 result 事件里（生产侧 Java 从 SSE result 帧取），
   eval_runner 曾从 LangGraph 返回 state 取——finalize return {} 恒空，
   导致 3 道总结题输出空、2 道待办题候选恒 []（夹具 bug，非模型问题）。
2. 夹具缺授权模拟：Q17/Q18 把无权会话消息直接喂给模型（真实链路由
   Java ensureAuthorized 拦截）。eval_runner 需按 conversations 成员判定 DENIED。
"""

from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

import pytest

_EVAL = Path(__file__).resolve().parents[1] / "eval" / "eval_runner.py"


def _load_module():
    spec = importlib.util.spec_from_file_location("eval_runner", _EVAL)
    mod = importlib.util.module_from_spec(spec)
    sys.modules["eval_runner"] = mod
    spec.loader.exec_module(mod)
    return mod


class TestResultFromEvents:
    def test_picks_latest_result_event_fixture_format(self):
        # 夹具 _ListEmitter 的存储形态：{"type","data":{"result":...}}
        events = [
            {"type": "status", "data": {"status": "MERGING"}},
            {"type": "result", "data": {"result": {"summary": "第一版"}}},
            {"type": "result", "data": {"result": {"summary": "最终版",
                                                   "inputs": {"message_ids": ["a"]}}}},
        ]
        mod = _load_module()
        assert mod._result_from_events(events)["summary"] == "最终版"

    def test_sse_frame_format(self):
        # EventEmitter SSE 帧形态：{"event","result"}
        events = [{"event": "result", "result": {"summary": "SSE版"}}]
        mod = _load_module()
        assert mod._result_from_events(events)["summary"] == "SSE版"

    def test_empty_when_no_result_event(self):
        mod = _load_module()
        assert mod._result_from_events([{"type": "status", "data": {}}]) == {}

    def test_todos_drafts_extracted(self):
        events = [{"type": "result", "data": {"result": {"drafts": [{"item": "订车"}],
                                                          "empty": False}}}]
        mod = _load_module()
        assert mod._result_from_events(events)["drafts"] == [{"item": "订车"}]


class TestActorAllowed:
    CONVS = [
        {"id": "g-outing", "type": "GROUP", "members": ["u-zhou", "u-wang", "bot"]},
        {"id": "g-restricted", "type": "GROUP", "members": ["u-lin", "u-su"]},
        {"id": "dm-work", "type": "DIRECT", "members": ["u-zhou", "u-li"]},
    ]

    def test_member_allowed(self):
        mod = _load_module()
        assert mod._actor_allowed("u-zhou", "g-outing", self.CONVS)

    def test_non_member_denied(self):
        mod = _load_module()
        assert not mod._actor_allowed("u-zhou", "g-restricted", self.CONVS)

    def test_unknown_conversation_denied(self):
        mod = _load_module()
        assert not mod._actor_allowed("u-zhou", "no-such", self.CONVS)

    def test_direct_both_sides_allowed(self):
        mod = _load_module()
        assert mod._actor_allowed("u-li", "dm-work", self.CONVS)
