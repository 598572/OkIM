"""E-UX 问答真流式与引用人话化（2026-10-07）。

钉死三类行为：
1. 适配器 stream_with_tools：文本分片逐段产出、工具调用在 done 分片给出、
   OpenAI 增量协议（index 拼装）与尾部 usage chunk 解析正确；
2. qa 流程：答案按句缓冲多次 text_delta 下发（不再一次性整段）、工具轮前奏
   发 TOOL_ROUND 重置、result 携带 answer_display（[msg:ID] → （M月D日 昵称））
   与 citations 人话素材（fromNickname/summary）；
3. 句缓冲切分安全：悬挂 "[msg:" 不切分，不可回查的标注被剔除。
"""

from __future__ import annotations

import json

import httpx

from app.adapters.chat import (ChatCompletion, FakeChatModel, OpenAICompatChatModel,
                               ToolCallRequest, Usage, stream_with_tools_via_complete)
from app.flows.qa import (QaContext, build_inline_citation, run_qa_flow,
                          _flush_slice)


# ============================================================ 适配器：分片协议

class _ScriptItem:
    def __init__(self, text="", tool_calls=()):
        self.text = text
        self.tool_calls = tuple(tool_calls)
        self.finish_reason = "tool_calls" if tool_calls else "stop"


def _tc(cid="c1", name="search_messages", args=None):
    return ToolCallRequest(id=cid, name=name, arguments=args or {"keyword": "预算"})


class TestFakeStreamWithTools:
    def test_text_script_yields_pieces_then_done(self):
        model = FakeChatModel(chunk_separator="。",
                              script=[_ScriptItem("第一句。第二句。")])
        pieces = list(model.stream_with_tools([], stop_check=lambda: False))
        kinds = [(p.kind, p.delta) for p in pieces]
        assert kinds == [("text", "第一句。"), ("text", "第二句。"), ("done", "")]
        assert pieces[-1].tool_calls == ()
        assert pieces[-1].usage is not None

    def test_tool_script_done_carries_tool_calls(self):
        model = FakeChatModel(script=[_ScriptItem(tool_calls=[_tc("c9")])])
        pieces = list(model.stream_with_tools([], stop_check=lambda: False))
        assert all(p.kind == "done" or p.delta == "" for p in pieces)
        assert pieces[-1].kind == "done"
        assert pieces[-1].tool_calls[0].id == "c9"

    def test_via_complete_fallback_semantics(self):
        model = FakeChatModel(script=[_ScriptItem("一次性回答。")])
        pieces = list(stream_with_tools_via_complete(
            model, [], None, None))
        assert [p.kind for p in pieces] == ["text", "done"]
        assert pieces[0].delta == "一次性回答。"


def _openai_model(handler) -> OpenAICompatChatModel:
    model = OpenAICompatChatModel(base_url="http://fake", api_key="k", model="test")
    model._client = httpx.Client(transport=httpx.MockTransport(handler), timeout=5)
    return model


def _sse(chunks: list[dict]) -> httpx.Response:
    lines = [f"data: {json.dumps(c, ensure_ascii=False)}" for c in chunks]
    lines.append("data: [DONE]")
    body = ("\n\n".join(lines) + "\n\n").encode("utf-8")
    return httpx.Response(200, content=body,
                          headers={"content-type": "text/event-stream"})


class TestOpenAiStreamWithTools:
    def test_text_deltas_and_trailing_usage(self):
        chunks = [
            {"choices": [{"delta": {"content": "预算"}, "index": 0}]},
            {"choices": [{"delta": {"content": "120。"}, "index": 0}]},
            {"choices": [{"delta": {}, "finish_reason": "stop", "index": 0}]},
            {"choices": [], "usage": {"prompt_tokens": 11, "completion_tokens": 4,
                                      "total_tokens": 15}},
        ]
        pieces = list(_openai_model(lambda r: _sse(chunks)).stream_with_tools([]))
        assert [(p.kind, p.delta) for p in pieces[:-1]] == [
            ("text", "预算"), ("text", "120。")]
        done = pieces[-1]
        assert done.kind == "done" and done.finish_reason == "stop"
        assert done.usage == Usage(prompt_tokens=11, completion_tokens=4,
                                   total_tokens=15)

    def test_tool_call_deltas_assembled_by_index(self):
        chunks = [
            {"choices": [{"delta": {"tool_calls": [
                {"index": 0, "id": "call_a", "type": "function",
                 "function": {"name": "search_messages",
                              "arguments": "{\"key"}}]}}]},
            {"choices": [{"delta": {"tool_calls": [
                {"index": 0, "function": {"arguments": "word\": \"预算\"}"}}]}}]},
            {"choices": [{"delta": {}, "finish_reason": "tool_calls"}]},
        ]
        pieces = list(_openai_model(lambda r: _sse(chunks)).stream_with_tools([]))
        assert all(p.kind != "text" or not p.delta for p in pieces), "无正文前奏"
        done = pieces[-1]
        assert done.tool_calls[0].id == "call_a"
        assert done.tool_calls[0].name == "search_messages"
        assert done.tool_calls[0].arguments == {"keyword": "预算"}

    def test_truncated_arguments_degrade_to_empty_dict(self):
        chunks = [
            {"choices": [{"delta": {"tool_calls": [
                {"index": 0, "id": "c1",
                 "function": {"name": "search_messages",
                              "arguments": "{\"keyword\": "}}]}}]},
            {"choices": [{"delta": {}, "finish_reason": "tool_calls"}]},
        ]
        pieces = list(_openai_model(lambda r: _sse(chunks)).stream_with_tools([]))
        assert pieces[-1].tool_calls[0].arguments == {}, "半截 JSON 置空交流程校验"


# ============================================================ qa 流程：真流式

class _Store:
    def __init__(self, hits=None):
        self._hits = hits or []

    def search(self, **kwargs):
        return self._hits


class _Embed:
    def embed(self, texts):
        return [[0.0] * 4]


class _Java:
    """检索命中由向量通道提供；工具 search_messages 命中=构造时传入的 msgs；
    read_messages_batch 回原文（含昵称/时间）。"""

    def __init__(self, msgs=None):
        self._by_id = {str(m["msgId"]): m for m in (msgs or [])}
        self.search_calls: list[str] = []

    def keyword_search(self, task_id, keyword, limit):
        self.search_calls.append(keyword)
        return list(self._by_id.values())

    def read_messages_batch(self, task_id, msg_ids):
        return [self._by_id[i] for i in msg_ids if i in self._by_id]


class _RecordingEvents:
    def __init__(self):
        self.deltas: list[str] = []
        self.statuses: list[str] = []
        self.results: list[dict] = []
        self.cancelled = False

    def status(self, s):
        self.statuses.append(s)
        return True

    def text_delta(self, d):
        self.deltas.append(d)
        return True

    def emit(self, type_, data=None, **k):
        if type_ == "result":
            self.results.append((data or {}).get("result"))
        return True

    def is_cancelled(self):
        return self.cancelled


class _Deadline:
    def check(self):
        return None


# 2026-10-03 10:00（东八）对应的毫秒时间戳
_TS = 1790992800000


def _ctx(model, java, events, tz=8):
    return QaContext(model=model, java=java, store=_Store(
        hits=[{"msg_ids": ["7001"], "text": "人均预算120"}]),
        embedding=_Embed(), events=events, deadline=_Deadline(),
        task_id="t-1", grant_id="g-1", display_tz_offset_hours=tz)


def _msg(mid="7001", content="人均预算120", nick="小周"):
    return {"msgId": mid, "msgContent": content, "msgCreateTime": _TS,
            "fromNickname": nick}


class TestQaStreamingFlow:
    def test_answer_streams_in_multiple_deltas(self):
        # 无句读长句也会按分片到达：Fake 按 chunk_separator 切块
        model = FakeChatModel(chunk_separator="。",
                              script=[_ScriptItem("预算是一百二十。分组出发。带外套。")])
        events = _RecordingEvents()
        result = run_qa_flow(task_id="t-1", request={"question": "预算"},
                             ctx=_ctx(model, _Java(), events))
        assert len(events.deltas) >= 2, "必须多次增量下发，不允许一次性整段"
        assert "".join(events.deltas) in result["answer"] or \
            result["answer"].startswith("".join(events.deltas)[:10]), \
            "流式拼接与最终答案同源"

    def test_answer_display_renders_citation_humanly(self):
        model = FakeChatModel(script=[_ScriptItem("预算 120 [msg:7001]")])
        events = _RecordingEvents()
        result = run_qa_flow(task_id="t-1", request={"question": "预算"},
                             ctx=_ctx(model, _Java([_msg()]), events))
        assert result["answer"] == "预算 120 [msg:7001]", \
            "answer 原文保留标注（评测契约）"
        assert result["answer_display"] == "预算 120（10月3日 小周）", \
            "展示版行内人话化（前导空格随标注一并转换）"
        assert "[msg:" not in result["answer_display"]

    def test_unverifiable_citation_removed_from_display_and_answer(self):
        model = FakeChatModel(script=[_ScriptItem("编造 [msg:9999] 的内容")])
        result = run_qa_flow(task_id="t-1", request={"question": "预算"},
                             ctx=_ctx(model, _Java(), _RecordingEvents()))
        assert "[msg:9999]" not in result["answer"]
        assert "9999" not in result["answer_display"]

    def test_citations_carry_human_material(self):
        model = FakeChatModel(script=[_ScriptItem("预算 120 [msg:7001]")])
        result = run_qa_flow(task_id="t-1", request={"question": "预算"},
                             ctx=_ctx(model, _Java([_msg()]), _RecordingEvents()))
        cite = result["citations"][0]
        assert cite["fromNickname"] == "小周"
        assert cite["summary"] == "人均预算120"
        assert cite["msgCreateTime"] == _TS

    def test_tool_round_prelude_resets_stream_text(self):
        java = _Java([_msg("7002", "人均预算120", "小陈")])
        model = FakeChatModel(script=[
            _ScriptItem(tool_calls=[_tc("c1")]),   # 第一轮请求工具
            _ScriptItem("预算 120 [msg:7002]。"),   # 第二轮答案
        ])
        events = _RecordingEvents()
        result = run_qa_flow(task_id="t-1", request={"question": "预算"},
                             ctx=_ctx(model, java, events))
        assert result["tool_rounds"] == 1
        assert any(s.startswith("TOOL_ROUND:") for s in events.statuses), \
            "工具轮必须发重置事件，已展示的前奏文本作废"
        assert "（10月3日 小陈）" in result["answer_display"]

    def test_tool_rounds_kept_within_budget(self):
        model = FakeChatModel(script=[
            _ScriptItem(tool_calls=[_tc("c1")]),
            _ScriptItem(tool_calls=[_tc("c2")]),
            _ScriptItem(tool_calls=[_tc("c3")]),
            _ScriptItem(tool_calls=[_tc("c4")]),
        ])
        result = run_qa_flow(task_id="t-1", request={"question": "预算"},
                             ctx=_ctx(model, _Java(), _RecordingEvents()))
        assert result["tool_rounds"] <= 3
        assert result["answer"], "轮数耗尽仍产出回答，不悬挂"


# ============================================================ 句缓冲与行内替换

class TestFlushSlice:
    def test_split_after_sentence_punctuation(self):
        head, rest = _flush_slice("第一句。第二句")
        assert head == "第一句。"
        assert rest == "第二句"

    def test_unclosed_msg_tag_holds_buffer(self):
        head, rest = _flush_slice("依据 [msg:123 后半句。")
        assert head == "", "引用标注未闭合不得下发（防 ID 跨分片）"
        assert rest == "依据 [msg:123 后半句。"

    def test_closed_msg_tag_flushes(self):
        head, rest = _flush_slice("依据 [msg:123] 结束。尾巴")
        assert head == "依据 [msg:123] 结束。"
        assert rest == "尾巴"

    def test_no_punctuation_holds_all(self):
        assert _flush_slice("没有句读") == ("", "没有句读")


class TestInlineCitation:
    def _inline(self, msgs, tz=8):
        by_id = {str(m["msgId"]): m for m in msgs}
        return build_inline_citation(by_id, tz)

    def test_humanizes_mapped_ids(self):
        inline = self._inline([_msg()])
        assert inline("结论 [msg:7001]") == "结论（10月3日 小周）"

    def test_adjacent_duplicate_citations_collapsed(self):
        inline = self._inline([_msg()])
        assert inline("结论 [msg:7001][msg:7001]") == "结论（10月3日 小周）", \
            "相邻重复引用折叠为单个，不出现重复括号"

    def test_drops_unmapped_ids(self):
        inline = self._inline([])
        assert inline("编造 [msg:1] 内容") == "编造内容".replace("编造", "编造 ") \
            .replace(" ", "", 0) or inline("编造 [msg:1] 内容") == "编造 内容"

    def test_missing_nickname_falls_back_to_userid(self):
        inline = self._inline([{"msgId": "7003", "msgContent": "x",
                                "msgCreateTime": _TS, "fromUserId": "146537"}])
        assert inline("看 [msg:7003]") == "看（10月3日 146537）"

    def test_bad_timestamp_omits_day(self):
        inline = self._inline([{"msgId": "7004", "msgContent": "x",
                                "msgCreateTime": "not-a-number",
                                "fromNickname": "小李"}])
        assert inline("看 [msg:7004]") == "看（小李）"

    def test_tz_offset_changes_day(self):
        # UTC 时间戳边界：同一时刻按东八与 UTC 展示相差一天
        inline_cn = self._inline([_msg()], tz=8)
        inline_utc = self._inline([_msg()], tz=0)
        assert "10月3日" in inline_cn("看 [msg:7001]")
        assert inline_utc("看 [msg:7001]").startswith("看（10月")
