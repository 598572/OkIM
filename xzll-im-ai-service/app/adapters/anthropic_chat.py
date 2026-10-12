"""Anthropic Messages 协议适配器（CH12-E 增补）。

适配供应商的 Anthropic 兼容端点（如智谱 open.bigmodel.cn/api/anthropic、
DeepSeek api.deepseek.com/anthropic）——与 OpenAI 兼容协议并列的第二类通路，
协议按各家当前公开文档核对。

协议要点：
- POST {base}/v1/messages；max_tokens 必填；
- 认证：Anthropic 官方用 x-api-key；供应商兼容网关普遍也收 Authorization: Bearer
  （Claude Code 的 ANTHROPIC_AUTH_TOKEN 语义）——两类头都带，双保险；
- 流式 SSE：content_block_delta.delta.text 为正文增量；usage 在
  message_start(input_tokens) 与 message_delta(output_tokens)。
"""

from __future__ import annotations

import json
import time
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field

import httpx

from app.adapters.chat import (ChatCompletion, ChatMessage, ChatModelError,
                               ToolCallRequest, ToolDef, Usage,
                               stream_with_tools_via_complete)


@dataclass
class AnthropicCompatChatModel:
    base_url: str
    api_key: str
    model: str
    timeout_seconds: float = 60.0
    max_output_tokens: int = 1024
    # 空流重试轮数上限（不含首轮）；生产实测智谱端点 ~50% 随机空流
    EMPTY_STREAM_RETRY: int = 2
    _client: httpx.Client | None = field(default=None, repr=False)

    def __post_init__(self) -> None:
        if not self.base_url or not self.api_key or not self.model:
            raise ChatModelError(
                "Anthropic 兼容 Chat 配置不完整（AI_CHAT_BASE_URL / AI_CHAT_API_KEY / AI_CHAT_MODEL）"
            )
        self._client = httpx.Client(timeout=self.timeout_seconds)

    def name(self) -> str:
        return self.model

    def _headers(self) -> dict[str, str]:
        return {
            "x-api-key": self.api_key,
            "Authorization": f"Bearer {self.api_key}",
            "anthropic-version": "2023-06-01",
            "Content-Type": "application/json",
        }

    def _endpoint(self) -> str:
        base = self.base_url.rstrip("/")
        return base if base.endswith("/v1/messages") else f"{base}/v1/messages"

    def _payload(self, messages: list[ChatMessage], stream: bool,
                 tools: list | None = None) -> dict:
        system = "\n".join(m.content for m in messages if m.role == "system"
                           and m.content)
        # R5：Anthropic 协议消息序列化——assistant 的 tool_use 块与 user 的
        # tool_result 块按内容块数组回传，tool_call_id 关联调用与结果
        convo = []
        for m in messages:
            if m.role == "system":
                continue
            if m.role == "assistant" and m.tool_calls:
                content_blocks = []
                if m.content:
                    content_blocks.append({"type": "text", "text": m.content})
                for tc in m.tool_calls:
                    content_blocks.append({"type": "tool_use", "id": tc.id,
                                           "name": tc.name, "input": tc.arguments})
                convo.append({"role": "assistant", "content": content_blocks})
            elif m.role == "tool":
                convo.append({"role": "user", "content": [{
                    "type": "tool_result", "tool_use_id": m.tool_call_id,
                    "content": m.content or ""}]})
            else:
                convo.append({"role": m.role, "content": m.content or ""})
        payload: dict = {
            "model": self.model,
            "max_tokens": self.max_output_tokens,
            "messages": convo,
            "stream": stream,
        }
        if system:
            payload["system"] = system
        if tools:
            # R5：Anthropic 工具协议（input_schema）；供应商兼容性以官方文档与实测核对
            payload["tools"] = [
                {"name": t.name, "description": t.description,
                 "input_schema": t.parameters}
                for t in tools]
        return payload

    @staticmethod
    def _extract_tool_calls(body: dict) -> tuple:
        """从响应 content 块提取 tool_use 调用（R5）。"""
        calls = []
        for block in body.get("content") or []:
            if block.get("type") == "tool_use":
                args = block.get("input")
                calls.append(ToolCallRequest(
                    id=block.get("id") or "",
                    name=block.get("name") or "",
                    arguments=args if isinstance(args, dict) else {}))
        return tuple(calls)

    @staticmethod
    def _raise_for(resp: httpx.Response) -> None:
        if resp.status_code == 429:
            raise ChatModelError("供应商限流(429)", status_code=429, retryable=True)
        if resp.status_code in (401, 403):
            raise ChatModelError("供应商认证失败", status_code=resp.status_code, retryable=False)
        if resp.status_code >= 400:
            raise ChatModelError(
                f"供应商错误 {resp.status_code}: {resp.text[:200]}",
                status_code=resp.status_code, retryable=resp.status_code >= 500,
            )

    @staticmethod
    def _usage(input_tokens: int | None, output_tokens: int | None) -> Usage | None:
        if input_tokens is None and output_tokens is None:
            return None
        return Usage(prompt_tokens=input_tokens, completion_tokens=output_tokens,
                     total_tokens=(input_tokens or 0) + (output_tokens or 0))

    def complete(self, messages: list[ChatMessage],
                 tools: list | None = None,
                 stop_check: "Callable[[], bool] | None" = None) -> ChatCompletion:
        """非流式补全（支持原生工具协议）。空响应（端点随机空 content，同 stream
        的静默失败）进程内重试，连续全空抛可重试错误。

        F05：stop_check 为真（取消/超时/租约接管）时不再发起下一次 HTTP 重试；
        F09：每次 HTTP 尝试的 usage 可得则累计，缺失计入 usage_missing_attempts。
        """
        assert self._client is not None
        total_usage: Usage | None = None
        attempts = 0
        attempts_with_usage = 0

        def _accumulate(raw: dict) -> None:
            nonlocal total_usage, attempts_with_usage
            inc = self._usage(raw.get("input_tokens"), raw.get("output_tokens"))
            if inc is None:
                return
            attempts_with_usage += 1
            if total_usage is None:
                total_usage = inc
            else:
                total_usage = Usage(
                    prompt_tokens=(total_usage.prompt_tokens or 0) + (inc.prompt_tokens or 0),
                    completion_tokens=(total_usage.completion_tokens or 0) + (inc.completion_tokens or 0),
                    total_tokens=(total_usage.total_tokens or 0) + (inc.total_tokens or 0))

        def _missing() -> int:
            return attempts - attempts_with_usage

        for attempt in range(self.EMPTY_STREAM_RETRY + 1):
            # round-4：每次真正发 HTTP 前复核停止状态（退避等待期间触发也不发）
            if stop_check is not None and stop_check():
                raise ChatModelError(
                    "任务已停止（取消/超时/租约失效），不再发起模型调用",
                    retryable=False)
            attempts += 1
            start = time.monotonic()
            try:
                resp = self._client.post(self._endpoint(), headers=self._headers(),
                                         json=self._payload(messages, stream=False,
                                                            tools=tools))
            except httpx.TimeoutException as exc:
                raise ChatModelError(f"模型调用超时: {exc}", retryable=True) from exc
            except httpx.HTTPError as exc:
                raise ChatModelError(f"模型调用网络错误: {exc}", retryable=True) from exc
            self._raise_for(resp)
            body = resp.json()
            _accumulate(body.get("usage") or {})
            text = "".join(block.get("text", "") for block in body.get("content", [])
                           if block.get("type") == "text")
            tool_calls = self._extract_tool_calls(body)
            if tool_calls:
                return ChatCompletion(
                    text=text,
                    usage=total_usage,
                    model=body.get("model") or self.model,
                    latency_ms=int((time.monotonic() - start) * 1000),
                    tool_calls=tool_calls,
                    finish_reason=body.get("stop_reason"),
                    usage_missing_attempts=_missing())
            if not text and body.get("stop_reason") == "max_tokens":
                # 思考型模型 reasoning 计入 max_tokens：预算耗尽返回空 text，
                # 重试同样耗尽，明确报错（2026-10-05 实锤）
                raise ChatModelError(
                    f"输出预算耗尽：max_tokens={self.max_output_tokens} 被模型推理"
                    f"（reasoning）消耗完，正文为空。请调大 AI_CHAT_MAX_OUTPUT_TOKENS",
                    retryable=False,
                )
            if text:
                return ChatCompletion(
                    text=text,
                    usage=total_usage,
                    model=body.get("model") or self.model,
                    latency_ms=int((time.monotonic() - start) * 1000),
                    usage_missing_attempts=_missing())
            if attempt < self.EMPTY_STREAM_RETRY:
                # F05：任务已取消/超时/租约失效 → 停止后续 HTTP 重试
                if stop_check is not None and stop_check():
                    raise ChatModelError(
                        "任务已停止（取消/超时/租约失效），不再重试模型调用",
                        retryable=False)
                time.sleep(0.5 * (attempt + 1))
        raise ChatModelError(
            f"模型调用连续 {self.EMPTY_STREAM_RETRY + 1} 次返回空响应（供应商静默失败）",
            retryable=True,
        )

    def stream(self, messages: list[ChatMessage],
               stop_check: "Callable[[], bool] | None" = None) -> Iterator[str]:
        """流式产出文本块。

        2026-10-01 实锤：智谱 anthropic 端点会随机返回 200+空 SSE 流（实测 8 次
        中 4 次，与内容/长度无关）。0-chunk 视为静默失败做进程内重试（此时用户
        尚无任何产出，重发不重复内容）；已有产出后正常结束不重试（重发会重复）。
        连续多轮全空才抛可重试错误，交由作业级租约重试兜底。
        F05：stop_check 为真时不再发起新一轮空流重试。
        """
        assert self._client is not None
        for attempt in range(self.EMPTY_STREAM_RETRY + 1):
            # round-4：每次真正发 HTTP 前复核停止状态（退避等待期间触发也不重发）
            if stop_check is not None and stop_check():
                raise ChatModelError(
                    "任务已停止（取消/超时/租约失效），不再发起流式调用",
                    retryable=False)
            produced = False
            stop_reason: str | None = None
            try:
                with self._client.stream("POST", self._endpoint(), headers=self._headers(),
                                         json=self._payload(messages, stream=True)) as resp:
                    if resp.status_code >= 400:
                        resp.read()
                        self._raise_for(resp)
                    for line in resp.iter_lines():
                        if not line or not line.startswith("data:"):
                            continue
                        payload = line[len("data:"):].strip()
                        if not payload or payload == "[DONE]":
                            continue
                        chunk = json.loads(payload)
                        ctype = chunk.get("type")
                        if ctype == "message_delta" and chunk.get("delta", {}).get("stop_reason"):
                            stop_reason = chunk["delta"]["stop_reason"]
                        if ctype == "content_block_delta":
                            delta = chunk.get("delta") or {}
                            if delta.get("type") == "text_delta" and delta.get("text"):
                                produced = True
                                yield delta["text"]
                if produced:
                    return
                if stop_reason == "max_tokens":
                    # 预算耗尽：0 产出 + stop_reason=max_tokens，重试同样耗尽
                    raise ChatModelError(
                        f"输出预算耗尽：max_tokens={self.max_output_tokens} 被模型推理"
                        f"（reasoning）消耗完，流式 0 产出。请调大 AI_CHAT_MAX_OUTPUT_TOKENS",
                        retryable=False,
                    )
                # 空流：短暂退避后重发（测试中 MockTransport 不受 sleep 影响）
                if attempt < self.EMPTY_STREAM_RETRY:
                    if stop_check is not None and stop_check():
                        raise ChatModelError(
                            "任务已停止（取消/超时/租约失效），不再重试流式调用",
                            retryable=False)
                    time.sleep(0.5 * (attempt + 1))
            except httpx.TimeoutException as exc:
                raise ChatModelError(f"模型流式调用超时: {exc}", retryable=True) from exc
            except httpx.HTTPError as exc:
                raise ChatModelError(f"模型流式调用网络错误: {exc}", retryable=True) from exc
        raise ChatModelError(
            f"模型流式调用连续 {self.EMPTY_STREAM_RETRY + 1} 次返回空流（供应商静默失败）",
            retryable=True,
        )

    def stream_with_tools(self, messages: list[ChatMessage],
                          tools: list[ToolDef] | None = None,
                          stop_check: "Callable[[], bool] | None" = None
                          ) -> Iterator[StreamPiece]:
        """Anthropic 通道暂回退非流式（文本语义一致，无逐字观感）：
        anthropic SSE 的工具调用增量（input_json_delta）拼装尚未实现，测试环境
        主通道为 OpenAI 兼容（stream_with_tools 原生实现）；需要时再升级。"""
        yield from stream_with_tools_via_complete(self, messages, tools, stop_check)


def build_anthropic_chat_model(settings) -> AnthropicCompatChatModel:
    return AnthropicCompatChatModel(
        base_url=settings.chat_base_url,
        api_key=settings.chat_api_key,
        model=settings.chat_model,
        timeout_seconds=settings.chat_timeout_seconds,
        max_output_tokens=settings.chat_max_output_tokens,
    )
