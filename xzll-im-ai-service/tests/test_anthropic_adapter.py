"""Anthropic 兼容适配器离线协议测试（httpx MockTransport，不触网）。

live 测试（test_live_providers.py）验证真实供应商；本文件验证协议实装本身：
content blocks 解析、usage 透传、SSE content_block_delta、双认证头、错误映射。
"""

from __future__ import annotations

import json

import httpx
import pytest

from app.adapters.anthropic_chat import AnthropicCompatChatModel
from app.adapters.chat import ChatMessage, ChatModelError

MSGS = [ChatMessage(role="system", content="sys"),
        ChatMessage(role="user", content="问")]


def _model(handler) -> AnthropicCompatChatModel:
    model = AnthropicCompatChatModel(base_url="http://fake/api/anthropic",
                                     api_key="k", model="glm-test")
    model._client = httpx.Client(transport=httpx.MockTransport(handler), timeout=5)
    return model


class TestComplete:
    def test_parses_text_blocks_and_usage(self):
        def handler(request: httpx.Request) -> httpx.Response:
            body = json.loads(request.content)
            assert body["model"] == "glm-test"
            assert body["max_tokens"] == 1024  # 协议必填
            assert body["system"] == "sys"  # system 独立字段
            assert body["messages"] == [{"role": "user", "content": "问"}]
            assert body["stream"] is False
            # 双认证头（Anthropic 官方 x-api-key + 供应商网关普遍收 Bearer）
            assert request.headers["x-api-key"] == "k"
            assert request.headers["Authorization"] == "Bearer k"
            assert request.headers["anthropic-version"]
            return httpx.Response(200, json={
                "model": "glm-test",
                "content": [{"type": "text", "text": "回答A"},
                            {"type": "other", "text": "忽略"},
                            {"type": "text", "text": "回答B"}],
                "usage": {"input_tokens": 10, "output_tokens": 4},
            })

        completion = _model(handler).complete(MSGS)
        assert completion.text == "回答A回答B"  # 只拼接 text 块
        assert completion.usage.prompt_tokens == 10
        assert completion.usage.total_tokens == 14

    def test_429_maps_to_retryable(self):
        with pytest.raises(ChatModelError) as exc:
            _model(lambda r: httpx.Response(429, json={"error": "x"})).complete(MSGS)
        assert exc.value.status_code == 429 and exc.value.retryable

    def test_missing_config_raises_clear_error(self):
        with pytest.raises(ChatModelError):
            AnthropicCompatChatModel(base_url="", api_key="", model="")

    def test_empty_complete_retries_then_succeeds(self):
        """complete 同样受端点随机空响应影响（2026-10-01 todos 提取实录）。"""
        calls = {"n": 0}

        def handler(request):
            calls["n"] += 1
            if calls["n"] == 1:
                return httpx.Response(200, json={"content": [], "usage": {}})
            return httpx.Response(200, json={"content": [{"type": "text", "text": "候选项"}],
                                             "usage": {"input_tokens": 1, "output_tokens": 1}})

        assert _model(handler).complete(MSGS).text == "候选项"
        assert calls["n"] == 2

    def test_persistent_empty_complete_raises_retryable(self):
        def handler(request):
            return httpx.Response(200, json={"content": [], "usage": {}})

        with pytest.raises(ChatModelError) as exc:
            _model(handler).complete(MSGS)
        assert exc.value.retryable


class TestStream:
    def test_parses_content_block_delta(self):
        sse = (
            'event: message_start\ndata: {"type":"message_start",'
            '"message":{"usage":{"input_tokens":12}}}\n\n'
            'event: content_block_delta\ndata: {"type":"content_block_delta",'
            '"delta":{"type":"text_delta","text":"你"}}\n\n'
            'event: content_block_delta\ndata: {"type":"content_block_delta",'
            '"delta":{"type":"text_delta","text":"好"}}\n\n'
            'event: message_stop\ndata: {"type":"message_stop"}\n\n'
        )

        def handler(request):
            assert json.loads(request.content)["stream"] is True
            return httpx.Response(200, content=sse.encode(),
                                  headers={"content-type": "text/event-stream"})

        assert "".join(_model(handler).stream(MSGS)) == "你好"

    def test_error_stream_reads_body_first(self):
        def handler(request):
            return httpx.Response(429, json={"error": "rate"})

        with pytest.raises(ChatModelError) as exc:
            "".join(_model(handler).stream(MSGS))
        assert exc.value.status_code == 429

    def test_empty_stream_retries_then_succeeds(self):
        """2026-10-01 实锤：智谱 anthropic 端点 ~50% 随机返回 200+空 SSE 流。
        0-chunk 必须静默重试（用户尚无任何产出，重发无重复），不能把空当成功。"""
        sse = (
            'event: content_block_delta\ndata: {"type":"content_block_delta",'
            '"delta":{"type":"text_delta","text":"恢复"}}\n\n'
        )
        calls = {"n": 0}

        def handler(request):
            calls["n"] += 1
            if calls["n"] == 1:
                return httpx.Response(200, content=b'event: message_stop\ndata: {"type":"message_stop"}\n\n',
                                      headers={"content-type": "text/event-stream"})
            return httpx.Response(200, content=sse.encode(),
                                  headers={"content-type": "text/event-stream"})

        assert "".join(_model(handler).stream(MSGS)) == "恢复"
        assert calls["n"] == 2

    def test_persistent_empty_stream_raises_retryable(self):
        def handler(request):
            return httpx.Response(200, content=b'event: message_stop\ndata: {"type":"message_stop"}\n\n',
                                  headers={"content-type": "text/event-stream"})

        with pytest.raises(ChatModelError) as exc:
            "".join(_model(handler).stream(MSGS))
        assert exc.value.retryable

    def test_partial_output_not_retried(self):
        """已有产出后的正常结束不得重发（重发会重复内容）。"""
        sse = (
            'event: content_block_delta\ndata: {"type":"content_block_delta",'
            '"delta":{"type":"text_delta","text":"只有一次"}}\n\n'
            'event: message_stop\ndata: {"type":"message_stop"}\n\n'
        )
        calls = {"n": 0}

        def handler(request):
            calls["n"] += 1
            return httpx.Response(200, content=sse.encode(),
                                  headers={"content-type": "text/event-stream"})

        assert "".join(_model(handler).stream(MSGS)) == "只有一次"
        assert calls["n"] == 1


class TestBuildFromSettings:
    def test_settings_binding(self):
        from app.adapters.anthropic_chat import build_anthropic_chat_model
        from app.config import Settings

        model = build_anthropic_chat_model(Settings(
            chat_base_url="http://x", chat_api_key="k", chat_model="m"))
        assert model.name() == "m"
        assert model._endpoint() == "http://x/v1/messages"

    def test_endpoint_keeps_explicit_v1_messages(self):
        from app.adapters.anthropic_chat import build_anthropic_chat_model
        from app.config import Settings

        model = build_anthropic_chat_model(Settings(
            chat_base_url="http://x/v1/messages", chat_api_key="k", chat_model="m"))
        assert model._endpoint() == "http://x/v1/messages"


class TestBudgetExhausted:
    """思考型模型 reasoning 计入 max_tokens：stop_reason=max_tokens + 空 text
    必须明确报错且不可重试，不得误报"供应商静默失败"。"""

    def test_complete_max_tokens_with_empty_text_raises_non_retryable(self):
        def handler(request):
            body = json.loads(request.content)
            assert body["max_tokens"] == 1024
            return httpx.Response(200, json={
                "content": [{"type": "thinking", "thinking": "思考"}],
                "stop_reason": "max_tokens"})

        with pytest.raises(ChatModelError) as exc:
            _model(handler).complete(MSGS)
        assert not exc.value.retryable
        assert "预算耗尽" in str(exc.value)

    def test_stream_max_tokens_zero_chunk_raises_non_retryable(self):
        sse = (
            'data: {"type":"message_start"}\n\n'
            'data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}\n\n'
            "data: [DONE]\n\n")

        def handler(request):
            return httpx.Response(200, content=sse.encode(),
                                  headers={"content-type": "text/event-stream"})

        with pytest.raises(ChatModelError) as exc:
            list(_model(handler).stream(MSGS))
        assert not exc.value.retryable
        assert "预算耗尽" in str(exc.value)
