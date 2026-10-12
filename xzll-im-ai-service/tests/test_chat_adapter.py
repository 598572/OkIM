"""Chat 适配器测试：假模型确定性、故障注入；OpenAI 兼容协议用 httpx MockTransport 验证。"""

from __future__ import annotations

import json

import httpx
import pytest

from app.adapters.chat import (
    ChatMessage,
    ChatModelError,
    FakeChatModel,
    OpenAICompatChatModel,
    UsageTrackingChatModel,
    build_chat_model,
)

MSGS = [ChatMessage(role="system", content="sys"),
        ChatMessage(role="user", content="总结这段讨论")]


class TestFakeModel:
    def test_complete_is_deterministic(self):
        a = FakeChatModel().complete(MSGS)
        b = FakeChatModel().complete(MSGS)
        assert a.text == b.text
        assert a.usage.prompt_tokens is not None

    def test_stream_yields_pieces_concatenating_to_full_text(self):
        model = FakeChatModel()
        full = model.complete(MSGS).text
        streamed = "".join(model.stream(MSGS))
        assert streamed == full

    def test_fail_times_injects_rate_limit(self):
        model = FakeChatModel(fail_times=2)
        for _ in range(2):
            with pytest.raises(ChatModelError) as exc:
                model.complete(MSGS)
            assert exc.value.status_code == 429
            assert exc.value.retryable
        model.complete(MSGS)  # 第三次成功


class TestUsageTracking:
    def test_records_last_usage(self):
        tracked = UsageTrackingChatModel(inner=FakeChatModel())
        tracked.complete(MSGS)
        assert tracked.last_usage is not None
        assert tracked.last_latency_ms is not None


def _openai_compat(handler) -> OpenAICompatChatModel:
    model = OpenAICompatChatModel(base_url="http://fake", api_key="k", model="test-model")
    model._client = httpx.Client(transport=httpx.MockTransport(handler), timeout=5)
    return model


class TestOpenAICompat:
    def test_complete_parses_choices_and_usage(self):
        def handler(request: httpx.Request) -> httpx.Response:
            body = json.loads(request.content)
            assert body["model"] == "test-model"
            assert body["messages"][0]["role"] == "system"
            assert "Authorization" in request.headers
            return httpx.Response(200, json={
                "model": "test-model",
                "choices": [{"message": {"role": "assistant", "content": "总结结果"}}],
                "usage": {"prompt_tokens": 10, "completion_tokens": 4, "total_tokens": 14},
            })

        completion = _openai_compat(handler).complete(MSGS)
        assert completion.text == "总结结果"
        assert completion.usage.total_tokens == 14
        assert completion.model == "test-model"

    def test_429_maps_to_retryable_rate_limit(self):
        def handler(request):
            return httpx.Response(429, json={"error": "rate limited"})

        with pytest.raises(ChatModelError) as exc:
            _openai_compat(handler).complete(MSGS)
        assert exc.value.status_code == 429 and exc.value.retryable

    def test_stream_parses_sse_deltas(self):
        sse = (
            'data: {"choices":[{"delta":{"content":"你"}}]}\n\n'
            'data: {"choices":[{"delta":{"content":"好"}}]}\n\n'
            "data: [DONE]\n\n"
        )

        def handler(request):
            return httpx.Response(200, content=sse.encode(), headers={
                "content-type": "text/event-stream"})

        assert "".join(_openai_compat(handler).stream(MSGS)) == "你好"

    def test_missing_config_raises_clear_error(self):
        with pytest.raises(ChatModelError):
            OpenAICompatChatModel(base_url="", api_key="", model="")


class TestBuild:
    def test_fake_by_default(self, monkeypatch):
        from app.config import Settings

        assert build_chat_model(Settings()).name() == "fake-chat"

    def test_unknown_provider_raises(self, monkeypatch):
        from app.config import Settings

        with pytest.raises(ChatModelError):
            build_chat_model(Settings(chat_provider="nope"))


class TestOpenAICompatEmptyRetry:
    """空响应重试：与 Anthropic 适配器对称（2026-10-05 群总结实录——
    DeepSeek 段 summarize 偶发空 content，段小结缺失导致降级结果不可用）。"""

    def test_empty_complete_retries_then_succeeds(self):
        calls = {"n": 0}

        def handler(request):
            calls["n"] += 1
            if calls["n"] == 1:
                return httpx.Response(200, json={"choices": [{"message": {"content": ""}}]})
            return httpx.Response(200, json={
                "choices": [{"message": {"content": "段小结内容"}}],
                "usage": {"prompt_tokens": 1, "completion_tokens": 5, "total_tokens": 6}})

        assert _openai_compat(handler).complete(MSGS).text == "段小结内容"
        assert calls["n"] == 2

    def test_persistent_empty_complete_raises_retryable(self):
        def handler(request):
            return httpx.Response(200, json={"choices": [{"message": {"content": ""}}]})

        with pytest.raises(ChatModelError) as exc:
            _openai_compat(handler).complete(MSGS)
        assert exc.value.retryable

    def test_empty_stream_retries_then_succeeds(self):
        calls = {"n": 0}
        sse = 'data: {"choices":[{"delta":{"content":"恢复"}}]}\n\ndata: [DONE]\n\n'

        def handler(request):
            calls["n"] += 1
            if calls["n"] == 1:
                return httpx.Response(200, content=b"data: [DONE]\n\n",
                                      headers={"content-type": "text/event-stream"})
            return httpx.Response(200, content=sse.encode(),
                                  headers={"content-type": "text/event-stream"})

        assert "".join(_openai_compat(handler).stream(MSGS)) == "恢复"
        assert calls["n"] == 2


class TestBudgetExhausted:
    """思考型模型 reasoning 计入 max_tokens：预算耗尽 = 200 + 空 content + length，
    必须明确报错且不可重试（重试同样耗尽），不得误报"供应商静默失败"。"""

    def test_complete_length_with_empty_content_raises_non_retryable(self):
        def handler(request):
            return httpx.Response(200, json={"choices": [{
                "message": {"content": "", "reasoning_content": "思考"},
                "finish_reason": "length"}]})

        with pytest.raises(ChatModelError) as exc:
            _openai_compat(handler).complete(MSGS)
        assert not exc.value.retryable
        assert "预算耗尽" in str(exc.value)
        assert "AI_CHAT_MAX_OUTPUT_TOKENS" in str(exc.value)

    def test_stream_length_zero_chunk_raises_non_retryable(self):
        sse = ('data: {"choices":[{"delta":{},"finish_reason":"length"}]}\n\n'
               "data: [DONE]\n\n")

        def handler(request):
            return httpx.Response(200, content=sse.encode(),
                                  headers={"content-type": "text/event-stream"})

        with pytest.raises(ChatModelError) as exc:
            list(_openai_compat(handler).stream(MSGS))
        assert not exc.value.retryable
        assert "预算耗尽" in str(exc.value)

    def test_complete_without_finish_reason_keeps_legacy_retry(self):
        """无 length 信号的纯空 content（真静默）仍走原重试逻辑。"""
        calls = {"n": 0}

        def handler(request):
            calls["n"] += 1
            return httpx.Response(200, json={"choices": [{"message": {"content": ""}}]})

        with pytest.raises(ChatModelError) as exc:
            _openai_compat(handler).complete(MSGS)
        assert calls["n"] == 3  # 首轮 + 2 次重试
        assert exc.value.retryable


class TestTaskScopedUsage:
    """R4 返工：用量按任务隔离——跨任务不得残留，多次调用按可得口径累计。"""

    def test_reset_usage_clears_accumulated(self):
        tracked = UsageTrackingChatModel(inner=FakeChatModel())
        tracked.complete(MSGS)
        tracked.complete(MSGS)
        assert tracked.task_usage()["calls_with_usage"] == 2
        tracked.reset_usage()
        usage = tracked.task_usage()
        assert usage["calls_with_usage"] == 0
        assert usage.get("prompt_tokens") in (None, 0)

    def test_multiple_calls_accumulate_not_last_only(self):
        inner = FakeChatModel()
        tracked = UsageTrackingChatModel(inner=inner)
        # FakeChatModel 的 prompt_tokens=输入字符数；两次不同输入应累加
        tracked.complete([ChatMessage(role="user", content="a" * 10)])
        tracked.complete([ChatMessage(role="user", content="b" * 30)])
        usage = tracked.task_usage()
        assert usage["calls_with_usage"] == 2
        assert usage["prompt_tokens"] == 40
        assert usage["completeness"] == "complete"

    def test_stream_only_task_marks_unknown_not_stale(self):
        # 流式调用用量不可得：reset 后只流式，不得报出上一任务的数值
        tracked = UsageTrackingChatModel(inner=FakeChatModel())
        tracked.complete(MSGS)  # 上一任务：非流式，有用量
        tracked.reset_usage()   # 下一任务开始
        list(tracked.stream(MSGS))  # 纯流式任务
        usage = tracked.task_usage()
        assert usage["completeness"] == "unknown"
        assert usage.get("prompt_tokens") in (None, 0)
        assert usage["calls_without_usage"] == 1

    def test_mixed_calls_mark_partial(self):
        tracked = UsageTrackingChatModel(inner=FakeChatModel())
        tracked.reset_usage()
        tracked.complete(MSGS)
        list(tracked.stream(MSGS))
        usage = tracked.task_usage()
        assert usage["completeness"] == "partial"
        assert usage["calls_with_usage"] == 1
        assert usage["calls_without_usage"] == 1
