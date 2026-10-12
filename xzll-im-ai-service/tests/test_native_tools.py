"""R5 原生 Function Calling 测试矩阵。

覆盖：两家适配器协议（请求构造/响应解析/结果回传 ID 对应）、qa 受控工具循环
（无工具/单工具/多工具/轮上限/未知工具/非法参数/文本 JSON 不执行/取消）、
FakeChatModel 工具脚本。
"""

from __future__ import annotations

import json

import httpx
import pytest

from app.adapters.anthropic_chat import AnthropicCompatChatModel
from app.adapters.chat import (ChatCompletion, ChatMessage, FakeChatModel,
                               OpenAICompatChatModel, ToolCallRequest, ToolDef,
                               UsageTrackingChatModel)
from app.flows.base import FlowError
from app.flows.qa import QaContext, TOOLS, run_qa_flow

MSGS = [ChatMessage(role="user", content="会里聊过预算吗")]

TOOLS_DEF = [ToolDef(name="search_messages", description="s",
                     parameters={"type": "object", "properties": {}})]


def _tool_call(cid="call_1", name="search_messages", args=None):
    return ToolCallRequest(id=cid, name=name, arguments=args or {"keyword": "预算"})


# ============================================================ OpenAI 兼容协议

def _openai_model(handler) -> OpenAICompatChatModel:
    model = OpenAICompatChatModel(base_url="http://fake", api_key="k", model="test")
    model._client = httpx.Client(transport=httpx.MockTransport(handler), timeout=5)
    return model


class TestOpenAIToolsProtocol:
    def test_request_carries_tools_and_tool_result_message(self):
        seen = {}

        def handler(request: httpx.Request) -> httpx.Response:
            seen["body"] = json.loads(request.content)
            return httpx.Response(200, json={"choices": [{
                "message": {"role": "assistant", "content": "预算 120"},
                "finish_reason": "stop"}]})

        model = _openai_model(handler)
        msgs = [
            ChatMessage(role="user", content="预算多少"),
            ChatMessage(role="assistant", content=None,
                        tool_calls=(_tool_call("call_9"),)),
            ChatMessage(role="tool", content='{"messages":[]}',
                        tool_call_id="call_9", name="search_messages"),
        ]
        model.complete(msgs, tools=TOOLS_DEF)
        body = seen["body"]
        assert body["tools"][0]["type"] == "function"
        assert body["tools"][0]["function"]["name"] == "search_messages"
        tool_msg = body["messages"][-1]
        assert tool_msg["role"] == "tool"
        assert tool_msg["tool_call_id"] == "call_9"
        assistant_msg = body["messages"][-2]
        assert assistant_msg["tool_calls"][0]["id"] == "call_9"
        assert assistant_msg["tool_calls"][0]["function"]["name"] == "search_messages"

    def test_response_tool_calls_parsed_with_id_name_args(self):
        def handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(200, json={"choices": [{
                "message": {"role": "assistant", "content": None, "tool_calls": [
                    {"id": "call_x", "type": "function",
                     "function": {"name": "search_messages",
                                  "arguments": "{\"keyword\": \"改期\"}"}}]},
                "finish_reason": "tool_calls"}]})

        completion = _openai_model(handler).complete(MSGS, tools=TOOLS_DEF)
        assert len(completion.tool_calls) == 1
        call = completion.tool_calls[0]
        assert call.id == "call_x"
        assert call.name == "search_messages"
        assert call.arguments == {"keyword": "改期"}
        assert completion.finish_reason == "tool_calls"

    def test_malformed_arguments_do_not_crash(self):
        def handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(200, json={"choices": [{
                "message": {"role": "assistant", "content": None, "tool_calls": [
                    {"id": "c1", "type": "function",
                     "function": {"name": "search_messages",
                                  "arguments": "not-json"}}]},
                "finish_reason": "tool_calls"}]})

        completion = _openai_model(handler).complete(MSGS, tools=TOOLS_DEF)
        assert completion.tool_calls[0].arguments == {"_raw": "not-json"}


# ============================================================ Anthropic 兼容协议

def _anthropic_model(handler) -> AnthropicCompatChatModel:
    model = AnthropicCompatChatModel(base_url="http://fake", api_key="k", model="test")
    model._client = httpx.Client(transport=httpx.MockTransport(handler), timeout=5)
    return model


class TestAnthropicToolsProtocol:
    def test_request_maps_to_input_schema_and_tool_result_block(self):
        seen = {}

        def handler(request: httpx.Request) -> httpx.Response:
            seen["body"] = json.loads(request.content)
            return httpx.Response(200, json={"content": [{"type": "text", "text": "答"}],
                                             "stop_reason": "end_turn"})

        model = _anthropic_model(handler)
        msgs = [
            ChatMessage(role="user", content="预算多少"),
            ChatMessage(role="assistant", content=None,
                        tool_calls=(_tool_call("toolu_9"),)),
            ChatMessage(role="tool", content='{"messages":[]}',
                        tool_call_id="toolu_9"),
        ]
        model.complete(msgs, tools=TOOLS_DEF)
        body = seen["body"]
        assert body["tools"][0]["name"] == "search_messages"
        assert body["tools"][0]["input_schema"]["type"] == "object"
        assert body["messages"][-1]["content"][0]["type"] == "tool_result"
        assert body["messages"][-1]["content"][0]["tool_use_id"] == "toolu_9"
        assert body["messages"][-2]["content"][0]["type"] == "tool_use"

    def test_response_tool_use_blocks_extracted(self):
        def handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(200, json={
                "content": [{"type": "tool_use", "id": "toolu_1",
                             "name": "read_message_context",
                             "input": {"msgId": "7001"}}],
                "stop_reason": "tool_use"})

        completion = _anthropic_model(handler).complete(MSGS, tools=TOOLS_DEF)
        assert completion.tool_calls[0].id == "toolu_1"
        assert completion.tool_calls[0].name == "read_message_context"
        assert completion.tool_calls[0].arguments == {"msgId": "7001"}


# ============================================================ qa 受控工具循环

class _RecordingJava:
    """记录工具调用的假 Java（边界由服务端控制，这里只返回固定原文）。"""

    def __init__(self, search_hits=None):
        self.search_calls: list[str] = []
        self._search_hits = search_hits or []

    def keyword_search(self, task_id, keyword, limit):
        self.search_calls.append(keyword)
        return self._search_hits

    def read_messages_batch(self, task_id, msg_ids):
        return []

    def read_message_context(self, task_id, msg_id, before=3, after=3):
        return {"target": {"msgId": msg_id, "msgContent": "上下文",
                           "msgCreateTime": 1}, "neighbors": []}

    def profile_stats(self, *, task_id: str):
        return {"friendCount": 7, "groupCount": 2,
                "groups": [{"groupName": "测试群聊001", "memberCount": 10}]}

    def recent_contacts(self, *, task_id: str):
        return {"contacts": [{"userId": "200", "name": "小王", "lastTimeMs": 1791320000000}]}


def _ctx(model, java, events):
    class _Store:
        def search(self, **kwargs):
            return []

    class _Embed:
        def embed(self, texts):
            return [[0.0]]

    return QaContext(model=model, java=java, store=_Store(), embedding=_Embed(),
                     events=events, deadline=_Deadline(), task_id="t-1",
                     grant_id="g-1")


class _Deadline:
    def check(self):
        return None


class _Events:
    def __init__(self):
        self.cancelled = False
        self.statuses: list[str] = []

    def status(self, s):
        self.statuses.append(s)

    def text_delta(self, d):
        return True

    def emit(self, *a, **k):
        return True

    def is_cancelled(self):
        return self.cancelled


def _completion(text="", tool_calls=()):
    return ChatCompletion(text=text, usage=None, model="fake", latency_ms=1,
                          tool_calls=tuple(tool_calls),
                          finish_reason="tool_calls" if tool_calls else "stop")


class TestQaNativeToolLoop:
    def _run(self, model, java=None):
        events = _Events()
        result = run_qa_flow(task_id="t-1", request={"question": "预算多少"},
                             ctx=_ctx(model, java or _RecordingJava(), events))
        return result, events

    def test_no_tool_direct_answer(self):
        model = FakeChatModel(script=[_completion("预算按 120 [msg:7001]")])
        result, _ = self._run(model)
        assert "120" in result["answer"]
        assert result["tool_rounds"] == 0

    def test_single_tool_round_then_answer(self):
        java = _RecordingJava(search_hits=[
            {"msgId": "7002", "msgContent": "人均预算120", "msgCreateTime": 2}])
        model = FakeChatModel(script=[
            _completion(tool_calls=[_tool_call("c1")]),
            _completion("人均预算 120 [msg:7002]"),
        ])
        result, _ = self._run(model, java)
        assert java.search_calls == ["预算多少", "预算"], "首轮检索+工具检索各一次"
        assert "120" in result["answer"]
        assert result["tool_rounds"] == 1
        assert "7002" in [c["msgId"] for c in result["citations"]]

    def test_tool_result_id_correspondence(self):
        java = _RecordingJava()
        model = FakeChatModel(script=[
            _completion(tool_calls=[_tool_call("c-abc")]),
            _completion("资料不足"),
        ])
        self._run(model, java)
        # 脚本消费后无法回查内部消息——通过 dispatch 语义验证：工具结果以
        # tool_call_id 关联（协议测试已覆盖序列化）；此处验证流程不因 ID 缺失而崩

    def test_round_limit_stops_with_answer_not_hang(self):
        # 模型连续 4 轮都请求工具：第 3 轮后强制停止，以已有资料作答
        model = FakeChatModel(script=[
            _completion(tool_calls=[_tool_call("c1")]),
            _completion(tool_calls=[_tool_call("c2")]),
            _completion(tool_calls=[_tool_call("c3")]),
            _completion(tool_calls=[_tool_call("c4")]),  # 不会被消费
            _completion(tool_calls=[_tool_call("c5")]),
        ])
        result, _ = self._run(model)
        assert result["tool_rounds"] <= 3
        assert result["answer"], "轮数耗尽必须产出回答（可为资料不足），不得悬挂"

    def test_unknown_tool_returns_error_to_model_not_crash(self):
        model = FakeChatModel(script=[
            _completion(tool_calls=[_tool_call("c1", name="create_todo")]),  # 未暴露
            _completion("资料不足"),
        ])
        result, _ = self._run(model)
        assert "资料不足" in result["answer"], "未知工具以错误结果回传，流程继续"

    def test_invalid_args_rejected(self):
        java = _RecordingJava()
        model = FakeChatModel(script=[
            _completion(tool_calls=[_tool_call("c1", args={"keyword": ""})]),
            _completion("资料不足"),
        ])
        result, _ = self._run(model, java)
        assert java.search_calls == ["预算多少"], "空关键词不执行工具检索（仅首轮检索）"

    def test_text_json_is_not_executed(self):
        # 模型正文里写 JSON 工具语法（旧协议习惯）——不得被执行
        model = FakeChatModel(script=[_completion(
            '预算没查到。```json {"tool": "search_messages", "keyword": "预算"} ```)')])
        java = _RecordingJava()
        result, _ = self._run(model, java)
        assert java.search_calls == ["预算多少"], "正文中的 JSON 示例不被执行（仅首轮检索）"

    def test_cancel_stops_flow(self):
        model = FakeChatModel(script=[_completion(tool_calls=[_tool_call("c1")])])
        events = _Events()
        events.cancelled = True
        with pytest.raises(FlowError) as exc:
            run_qa_flow(task_id="t-1", request={"question": "预算"},
                        ctx=_ctx(model, _RecordingJava(), events))
        assert "取消" in str(exc.value)

    def test_outbound_tool_results_traced_with_overlimit(self, capsys):
        """R0-5：出站载荷原样留痕——下一次模型请求收到的全部工具结果（含超额
        未执行错误、ID 与声明一一对应），且为授权过滤后的最终内容；工具声明
        随任务留痕。dispatch 原始日志不能替代出站载荷。"""
        java = _RecordingJava(search_hits=[
            {"msgId": "7002", "msgContent": "人均预算120", "msgCreateTime": 2}])
        model = FakeChatModel(script=[
            _completion(tool_calls=[_tool_call("c1"), _tool_call("c2"),
                                    _tool_call("c3")]),
            _completion("人均预算 120 [msg:7002]"),
        ])
        self._run(model, java)
        out = capsys.readouterr().out
        declared = [ln for ln in out.splitlines()
                    if "[qa-trace] tools_declared" in ln]
        outbound = [ln for ln in out.splitlines()
                    if "[qa-trace] tool_results_outbound" in ln]
        assert declared and "search_messages" in declared[0], "工具声明须留痕"
        assert outbound, "出站工具结果载荷须留痕"
        payload = json.loads(outbound[0].split(" ", 2)[2])
        results = payload["next_request_tool_results"]
        assert [t["tool_call_id"] for t in results] == ["c1", "c2", "c3"], \
            "assistant 声明的全部调用 ID 都有对应结果消息（F06 全量回传）"
        over = [t for t in results if t["tool_call_id"] == "c3"]
        assert len(over) == 1 and "未执行" in over[0]["content"], \
            "超额调用回传未执行错误（每轮上限 2：c1/c2 执行、c3 未执行）"

    def test_usage_accounting_across_tool_rounds(self):
        # 工具循环多次 complete：用量按任务累计（R4 口径）
        tracked = UsageTrackingChatModel(inner=FakeChatModel(script=[
            _completion(tool_calls=[_tool_call("c1")]),
            _completion("最终回答"),
        ]))
        tracked.reset_usage()
        tracked.complete(MSGS, tools=TOOLS_DEF)
        tracked.complete(MSGS, tools=TOOLS_DEF)
        usage = tracked.task_usage()
        assert usage["calls_with_usage"] == 2
        assert usage["completeness"] == "complete"


def test_get_my_stats_tool_returns_profile_without_msg_ids():
    """M3+ 能力扩展：get_my_stats 返回本人概览（无 msgId，不进来源集合）。"""
    from types import SimpleNamespace

    from app.flows.qa import _dispatch_tool
    from app.adapters.chat import ToolCallRequest

    java = _RecordingJava()
    ctx = _ctx(model=SimpleNamespace(name="m"), java=java, events=_Events())
    out = _dispatch_tool(ctx, ToolCallRequest(id="c1", name="get_my_stats",
                                              arguments={}))
    import json as _json
    data = _json.loads(out)
    assert data["friendCount"] == 7
    assert data["groups"][0]["groupName"] == "测试群聊001"
    # 概览不含消息：不得被误当消息来源
    assert "messages" not in data and "neighbors" not in data


def test_get_my_stats_declared_in_tools():
    """工具声明对外可见（模型可选用）。"""
    from app.flows.qa import TOOLS
    names = [t.name for t in TOOLS]
    assert "get_my_stats" in names
    assert "search_messages" in names


def test_get_recent_contacts_tool_returns_contacts():
    """round-5 能力扩展：get_recent_contacts 返回最近联系人（无 msgId）。"""
    from types import SimpleNamespace

    from app.flows.qa import _dispatch_tool
    from app.adapters.chat import ToolCallRequest

    java = _RecordingJava()
    ctx = _ctx(model=SimpleNamespace(name="m"), java=java, events=_Events())
    out = _dispatch_tool(ctx, ToolCallRequest(id="c2", name="get_recent_contacts",
                                              arguments={}))
    import json as _json
    data = _json.loads(out)
    assert data["contacts"][0]["name"] == "小王"
    assert "messages" not in data


def test_recent_contacts_declared_in_tools():
    from app.flows.qa import TOOLS
    assert "get_recent_contacts" in [t.name for t in TOOLS]


def test_reranker_injected_reorders_and_degraded_falls_back():
    """E1 重排接入主链：重排生效改变顺序；异常如实回退原序。"""
    from types import SimpleNamespace

    from app.flows.qa import _question_terms  # noqa: F401  (存在性)
    from app.flows.qa import QaContext, retrieve_candidates

    class _Java:
        def keyword_search(self, task_id, keyword, limit=10):
            # 关键词通道给三条候选（向量通道空），供融合后重排
            return [{"msgId": "1"}, {"msgId": "2"}, {"msgId": "3"}]

        def read_messages_batch(self, task_id, msg_ids):
            return [{"msgId": mid, "msgContent": f"内容{mid}"} for mid in msg_ids]

    class _Store:
        def search(self, **kwargs):
            return []

    class _Embed:
        def embed(self, texts):
            return [[0.0] for _ in texts]

    class _Events:
        statuses: list

        def status(self, s):
            self.statuses.append(s)

        def __init__(self):
            self.statuses = []

    class _RerankOk:
        def rank(self, question, candidates, stop_check=None):
            # 反转原序，证明重排生效
            return SimpleNamespace(candidates=list(reversed(candidates)),
                                   scores=[1.0] * len(candidates),
                                   degraded=False, model="test", skipped=False)

    class _Model:
        def name(self):
            return "m"

    ctx = QaContext(model=_Model(), java=_Java(), store=_Store(),
                    embedding=_Embed(), events=_Events(), deadline=_Deadline(),
                    task_id="t-1", grant_id="g-1", reranker=_RerankOk())
    ordered, _ = retrieve_candidates(ctx, "问题")
    assert [m["msgId"] for m in ordered] == ["3", "2", "1"], ordered

    class _RerankBoom:
        def rank(self, question, candidates, stop_check=None):
            raise RuntimeError("boom")

    ctx2 = QaContext(model=_Model(), java=_Java(), store=_Store(),
                     embedding=_Embed(), events=_Events(), deadline=_Deadline(),
                     task_id="t-2", grant_id="g-1", reranker=_RerankBoom())
    ordered2, _ = retrieve_candidates(ctx2, "问题")
    assert [m["msgId"] for m in ordered2] == ["1", "2", "3"], "异常必须回退原序"


def test_get_my_moments_tool_returns_posts():
    """round-7 朋友圈工具：返回本人帖子（无 msgId，不进来源集合）。"""
    from types import SimpleNamespace

    from app.flows.qa import _dispatch_tool
    from app.adapters.chat import ToolCallRequest

    class _JavaMoments:
        def recent_moments(self, *, task_id):
            return {"moments": [
                {"postId": "24", "content": "吃", "likeCount": 0,
                 "commentCount": 0, "mediaCount": 2, "createdAtMs": 1791290815000}]}

    ctx = _ctx(model=SimpleNamespace(name="m"), java=_JavaMoments(), events=_Events())
    out = _dispatch_tool(ctx, ToolCallRequest(id="c9", name="get_my_moments",
                                              arguments={}))
    import json as _json
    data = _json.loads(out)
    assert data["moments"][0]["content"] == "吃"
    assert "messages" not in data


def test_get_my_moments_declared_in_tools():
    from app.flows.qa import TOOLS
    assert "get_my_moments" in [t.name for t in TOOLS]


def test_personal_tools_filtered_for_group_public_mode():
    """安全收口（独立复核 2026-10-08）：群公开任务不得声明个人数据工具。"""
    from app.flows.qa import TOOLS, personal_tools
    personal = personal_tools()
    assert set(personal) == {"get_my_stats", "get_recent_contacts", "get_my_moments"}
    # 群公开模式有效工具集=TOOLS 减个人数据工具
    group_effective = [t.name for t in TOOLS if t.name not in personal]
    assert "search_messages" in group_effective
    assert "read_message_context" in group_effective
    assert not (set(personal) & set(group_effective))


def test_dispatch_personal_tool_blocked_for_group_public():
    """分发侧双保险：GROUP_PUBLIC 任务调个人数据工具必须拒绝（防伪造 tool_calls）。"""
    from types import SimpleNamespace

    from app.flows.qa import QaContext, _dispatch_tool
    from app.adapters.chat import ToolCallRequest

    class _Java:
        def my_stats(self, task_id):
            return {"friendCount": 7}

        def __getattr__(self, name):
            raise AssertionError("不应调用其他方法")

    class _Model:
        def name(self):
            return "m"

    # QaContext 需要 request 属性供 _dispatch_tool 检查 mode
    ctx = QaContext(model=_Model(), java=_Java(), store=SimpleNamespace(),
                    embedding=SimpleNamespace(), events=_Events(),
                    deadline=_Deadline(), task_id="t-g", grant_id="g-1")
    ctx.group_public = True
    out = _dispatch_tool(ctx, ToolCallRequest(id="c1", name="get_my_stats",
                                              arguments={}))
    import json as _json
    data = _json.loads(out)
    assert "不适用于群公开任务" in data.get("error", ""), data
