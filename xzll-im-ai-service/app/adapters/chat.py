"""Chat 模型适配层。

两类实现：
- FakeChatModel：完全确定性的离线模型，用于协议、流程与故障注入测试。
  它的输出永远不能被当作“在线模型成功”的证据（开发方案 §4、§8）。
- OpenAICompatChatModel：OpenAI 兼容 /chat/completions 协议（GLM、DeepSeek、
  通义等供应商普遍兼容），支持流式与非流式，透传供应商返回的 usage；
  供应商未返回用量时记为未知，不编造精确费用（开发方案 §7.3）。
"""

from __future__ import annotations

import json
import time
from collections.abc import Iterator
from dataclasses import dataclass, field
from typing import Callable, Protocol

import httpx


class ChatModelError(RuntimeError):
    """模型调用失败（网络、超时、限流、供应商错误码）。"""

    def __init__(self, message: str, *, status_code: int | None = None, retryable: bool = False):
        super().__init__(message)
        self.status_code = status_code
        self.retryable = retryable


@dataclass(frozen=True)
class ToolDef:
    """工具定义（名称/描述/JSON Schema 参数），适配层各自映射到供应商协议。"""

    name: str
    description: str
    parameters: dict


@dataclass(frozen=True)
class ToolCallRequest:
    """模型请求的工具调用（原生 tool_calls，R5：替代文本 JSON 解析）。"""

    id: str
    name: str
    arguments: dict


@dataclass(frozen=True)
class ChatMessage:
    """对话消息。

    - role: system | user | assistant | tool
    - tool_calls: assistant 消息携带的工具调用（回传给供应商保持上下文）
    - tool_call_id/name: role=tool 的结果消息，关联对应调用
    """

    role: str  # system | user | assistant | tool
    content: str | None = None
    tool_calls: tuple[ToolCallRequest, ...] | None = None
    tool_call_id: str | None = None
    name: str | None = None


@dataclass(frozen=True)
class Usage:
    prompt_tokens: int | None = None
    completion_tokens: int | None = None
    total_tokens: int | None = None

    def as_dict(self) -> dict:
        return {
            "prompt_tokens": self.prompt_tokens,
            "completion_tokens": self.completion_tokens,
            "total_tokens": self.total_tokens,
        }


@dataclass(frozen=True)
class ChatCompletion:
    text: str
    usage: Usage | None
    model: str
    latency_ms: int
    tool_calls: tuple[ToolCallRequest, ...] = ()  # 非空=模型请求工具调用
    finish_reason: str | None = None
    # F09：本次调用中未回传 usage 的 HTTP 尝试数（含重试）——
    # >0 表示可得用量不完整，统计层据此标 partial，不得冒充整任务成本
    usage_missing_attempts: int = 0


@dataclass(frozen=True)
class StreamPiece:
    """带工具声明的流式调用分片（E-UX 问答真流式）。

    - kind="text"：正文增量（delta），调用方逐段下发客户端；
    - kind="done"：流结束元数据——模型请求的工具调用（增量拼装后的完整结果）、
      结束原因与可得用量。工具调用与文本互斥出现（同一流中先出的文本是模型
      在发起工具调用前的正文前奏，调用方负责重置已展示文本）。
    """

    kind: str  # "text" | "done"
    delta: str = ""
    tool_calls: tuple[ToolCallRequest, ...] = ()
    finish_reason: str | None = None
    usage: Usage | None = None


def stream_with_tools_via_complete(
        model: "ChatModel", messages: list[ChatMessage],
        tools: list[ToolDef] | None,
        stop_check: "Callable[[], bool] | None") -> Iterator[StreamPiece]:
    """未实现原生流式+工具的适配器的回退：非流式补全后一次性产出。

    文本语义与真流式一致（先 text 后 done），仅失去逐字观感；供 Anthropic
    通道与离线场景复用。
    """
    completion = model.complete(messages, tools=tools, stop_check=stop_check)
    if completion.text:
        yield StreamPiece(kind="text", delta=completion.text)
    yield StreamPiece(kind="done", tool_calls=completion.tool_calls,
                      finish_reason=completion.finish_reason,
                      usage=completion.usage)


class ChatModel(Protocol):
    """统一的模型适配协议：非流式与流式两种调用；非流式支持原生工具协议。

    stop_check（F05）：流程注入的停止源——取消/超时/租约接管任一触发后，
    适配器内部的后续 HTTP 重试必须停止（不要求撤回已发出的请求）。
    """

    def name(self) -> str: ...

    def complete(self, messages: list[ChatMessage],
                 tools: list[ToolDef] | None = None,
                 stop_check: "Callable[[], bool] | None" = None) -> ChatCompletion: ...

    def stream(self, messages: list[ChatMessage],
               stop_check: "Callable[[], bool] | None" = None) -> Iterator[str]:
        """逐段产出文本增量；用量等信息在流结束时不可获得（由实现另行说明）。"""
        ...

    def stream_with_tools(self, messages: list[ChatMessage],
                          tools: list[ToolDef] | None = None,
                          stop_check: "Callable[[], bool] | None" = None
                          ) -> Iterator[StreamPiece]:
        """带工具声明的流式调用（E-UX）：文本逐段产出、工具调用流结束给出。"""
        ...


# ---------------------------------------------------------------- Fake 实现


@dataclass
class FakeChatModel:
    """确定性假模型。

    - 非流式：回显结构性确认文本（包含输入要点数量与首条消息摘要），便于断言；
    - 流式：按固定词块切分产出，模拟增量到达；
    - ``fail_times``：让前 N 次 complete/stream 抛出可重试错误，用于故障注入
      （模型超时、429 限流的复现不依赖真实供应商）。
    """

    model_name: str = "fake-chat"
    fail_times: int = 0
    chunk_separator: str = "。"
    script: list = field(default_factory=list)  # R5：预置 ChatCompletion 响应队列
    _calls: int = field(default=0, repr=False)

    @property
    def _script(self) -> list:
        return self.script

    def name(self) -> str:
        return self.model_name

    def _maybe_fail(self) -> None:
        self._calls += 1
        if self._calls <= self.fail_times:
            raise ChatModelError("fake rate limit (429)", status_code=429, retryable=True)

    def _build_text(self, messages: list[ChatMessage]) -> str:
        user_msgs = [m for m in messages if m.role == "user"]
        system_msgs = [m for m in messages if m.role == "system"]
        parts = [f"[fake-{self.model_name}]"]
        if system_msgs:
            parts.append(f"收到系统指令{len(system_msgs)}条")
        parts.append(f"基于{len(user_msgs)}条输入生成总结")
        first = next((m.content for m in reversed(user_msgs) if m.content), "")
        if first:
            parts.append(f"首段要点：{first[:40]}")
        return "；".join(parts) + "。"

    def complete(self, messages: list[ChatMessage],
                 tools: list[ToolDef] | None = None,
                 stop_check: "Callable[[], bool] | None" = None) -> ChatCompletion:
        self._maybe_fail()
        start = time.monotonic()
        # 工具脚本模式（R5）：预置响应队列，供流程/协议测试编排
        if self._script:
            completion = self._script.pop(0)
            usage = Usage(prompt_tokens=10, completion_tokens=5, total_tokens=15)
            return ChatCompletion(text=completion.text, usage=usage, model=self.model_name,
                                  latency_ms=1, tool_calls=completion.tool_calls,
                                  finish_reason=completion.finish_reason)
        text = self._build_text(messages)
        return ChatCompletion(
            text=text,
            usage=Usage(prompt_tokens=sum(len(m.content or "") for m in messages),
                        completion_tokens=len(text), total_tokens=None),
            model=self.model_name,
            latency_ms=int((time.monotonic() - start) * 1000),
        )

    def stream(self, messages: list[ChatMessage],
               stop_check: "Callable[[], bool] | None" = None) -> Iterator[str]:
        self._maybe_fail()
        text = self._build_text(messages)
        for piece in text.split(self.chunk_separator):
            if piece:
                yield piece + self.chunk_separator

    def stream_with_tools(self, messages: list[ChatMessage],
                          tools: list[ToolDef] | None = None,
                          stop_check: "Callable[[], bool] | None" = None
                          ) -> Iterator[StreamPiece]:
        """脚本模式与非脚本模式都按 chunk_separator 逐块产出（模拟真流式），
        工具调用在流结束的 done 分片给出——供流程测试断言增量下发次数。"""
        self._maybe_fail()
        if self._script:
            completion = self._script.pop(0)
            text = completion.text or ""
        else:
            text = self._build_text(messages)
            completion = None
        parts = text.split(self.chunk_separator)
        for i, piece in enumerate(parts):
            if piece:
                # 末块不补分隔符：原文没有句读结尾时不得添加模型未产出的字符
                delta = piece + (self.chunk_separator if i < len(parts) - 1 else "")
                yield StreamPiece(kind="text", delta=delta)
        if completion is not None:
            yield StreamPiece(kind="done", tool_calls=completion.tool_calls,
                              finish_reason=getattr(completion, "finish_reason", None),
                              usage=Usage(prompt_tokens=10, completion_tokens=5,
                                          total_tokens=15))
        else:
            yield StreamPiece(kind="done", finish_reason="stop",
                              usage=Usage(
                                  prompt_tokens=sum(len(m.content or "") for m in messages),
                                  completion_tokens=len(text), total_tokens=None))


# ------------------------------------------------- OpenAI 兼容实现


@dataclass
class OpenAICompatChatModel:
    base_url: str
    api_key: str
    model: str
    timeout_seconds: float = 60.0
    max_output_tokens: int = 1024
    # 附加请求体（如 DeepSeek V4.1 的 {"thinking":{"type":"enabled"}}）——
    # 逐键合并进 payload（官方 thinking_mode 文档：带 tools 请求需显式开启思考）
    extra_body: dict | None = None
    # 空响应重试轮数上限（不含首轮）；与 Anthropic 适配器同语义
    EMPTY_RETRY: int = 2
    _client: httpx.Client | None = field(default=None, repr=False)

    def __post_init__(self) -> None:
        if not self.base_url or not self.api_key or not self.model:
            raise ChatModelError(
                "OpenAI 兼容 Chat 配置不完整（AI_CHAT_BASE_URL / AI_CHAT_API_KEY / AI_CHAT_MODEL）"
            )
        self._client = httpx.Client(timeout=self.timeout_seconds)

    def name(self) -> str:
        return self.model

    def _payload(self, messages: list[ChatMessage], stream: bool,
                 tools: list[ToolDef] | None = None) -> dict:
        # R5：role=tool 的结果消息按 OpenAI 协议序列化（tool_call_id 关联）
        serialized = []
        for m in messages:
            entry: dict = {"role": m.role, "content": m.content}
            if m.role == "assistant" and m.tool_calls:
                entry["tool_calls"] = [
                    {"id": tc.id, "type": "function",
                     "function": {"name": tc.name,
                                  "arguments": json.dumps(tc.arguments, ensure_ascii=False)}}
                    for tc in m.tool_calls]
                entry["content"] = m.content  # 中间轮可为 None
            if m.role == "tool":
                entry["tool_call_id"] = m.tool_call_id
                if m.name:
                    entry["name"] = m.name
            serialized.append(entry)
        payload: dict = {
            "model": self.model,
            "messages": serialized,
            "max_tokens": self.max_output_tokens,
            "stream": stream,
            **({"stream_options": {"include_usage": True}} if stream else {}),
        }
        if tools:
            # R5：原生工具协议（DeepSeek OpenAI 兼容：api-docs.deepseek.com/guides/tool_calls）
            payload["tools"] = [
                {"type": "function",
                 "function": {"name": t.name, "description": t.description,
                              "parameters": t.parameters}}
                for t in tools]
        if self.extra_body:
            payload.update(self.extra_body)
        return payload

    @staticmethod
    def _parse_tool_calls(message: dict) -> tuple[ToolCallRequest, ...]:
        calls = []
        for raw in message.get("tool_calls") or []:
            fn = raw.get("function") or {}
            try:
                args = json.loads(fn.get("arguments") or "{}")
            except json.JSONDecodeError:
                args = {"_raw": fn.get("arguments")}
            calls.append(ToolCallRequest(id=raw.get("id") or "",
                                         name=fn.get("name") or "",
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
                status_code=resp.status_code,
                retryable=resp.status_code >= 500,
            )

    def complete(self, messages: list[ChatMessage],
                 tools: list[ToolDef] | None = None,
                 stop_check: "Callable[[], bool] | None" = None) -> ChatCompletion:
        """非流式补全（支持原生工具协议）。空 content 且 finish_reason=length 视为
        预算耗尽（明确报错）；含 tool_calls 时不视为空响应。

        F05：stop_check 为真（取消/超时/租约接管）时不再发起下一次 HTTP 重试；
        F09：每次 HTTP 尝试的 usage 可得则累计，缺失计入 usage_missing_attempts。
        """
        assert self._client is not None
        total_usage: Usage | None = None
        attempts = 0
        attempts_with_usage = 0

        def _accumulate(raw: dict) -> None:
            nonlocal total_usage, attempts_with_usage
            if not raw:
                return
            attempts_with_usage += 1
            inc = Usage(prompt_tokens=raw.get("prompt_tokens"),
                        completion_tokens=raw.get("completion_tokens"),
                        total_tokens=raw.get("total_tokens"))
            if total_usage is None:
                total_usage = inc
            else:
                total_usage = Usage(
                    prompt_tokens=(total_usage.prompt_tokens or 0) + (inc.prompt_tokens or 0),
                    completion_tokens=(total_usage.completion_tokens or 0) + (inc.completion_tokens or 0),
                    total_tokens=(total_usage.total_tokens or 0) + (inc.total_tokens or 0))

        def _missing() -> int:
            return attempts - attempts_with_usage

        for attempt in range(self.EMPTY_RETRY + 1):
            # round-4：每次真正发 HTTP 前复核停止状态（退避等待期间取消/超时/接管
            # 也不得发出下一次请求——检查点从 sleep 前前移到请求前）
            if stop_check is not None and stop_check():
                raise ChatModelError(
                    "任务已停止（取消/超时/租约失效），不再发起模型调用",
                    retryable=False)
            attempts += 1
            start = time.monotonic()
            try:
                resp = self._client.post(
                    f"{self.base_url.rstrip('/')}/chat/completions",
                    headers={"Authorization": f"Bearer {self.api_key}"},
                    json=self._payload(messages, stream=False, tools=tools),
                )
            except httpx.TimeoutException as exc:
                raise ChatModelError(f"模型调用超时: {exc}", retryable=True) from exc
            except httpx.HTTPError as exc:
                raise ChatModelError(f"模型调用网络错误: {exc}", retryable=True) from exc
            self._raise_for(resp)
            body = resp.json()
            choice = (body.get("choices") or [{}])[0]
            message = choice.get("message") or {}
            tool_calls = self._parse_tool_calls(message)
            text = message.get("content") or ""
            _accumulate(body.get("usage") or {})
            if tool_calls:
                # R5：模型请求工具调用——直接返回（空 content 属正常）
                return ChatCompletion(
                    text="",
                    usage=total_usage,
                    model=body.get("model") or self.model,
                    latency_ms=int((time.monotonic() - start) * 1000),
                    tool_calls=tool_calls,
                    finish_reason=choice.get("finish_reason"),
                    usage_missing_attempts=_missing())
            if not text and choice.get("finish_reason") == "length":
                # 预算耗尽不是"静默失败"：思考型模型 reasoning token 计入 max_tokens，
                # 重试同样耗尽，明确报错并给出解法（2026-10-05 实锤）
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
                    finish_reason=choice.get("finish_reason"),
                    usage_missing_attempts=_missing())
            if attempt < self.EMPTY_RETRY:
                # F05：任务已取消/超时/租约失效 → 停止后续 HTTP 重试
                if stop_check is not None and stop_check():
                    raise ChatModelError(
                        "任务已停止（取消/超时/租约失效），不再重试模型调用",
                        retryable=False)
                time.sleep(0.5 * (attempt + 1))
        raise ChatModelError(
            f"模型调用连续 {self.EMPTY_RETRY + 1} 次返回空响应（供应商静默失败）",
            retryable=True,
        )

    def stream(self, messages: list[ChatMessage],
               stop_check: "Callable[[], bool] | None" = None) -> Iterator[str]:
        """流式解析 SSE：data: {...} 行。0-chunk 空流静默重试（无产出时安全重发），
        连续全空抛可重试错误——与 Anthropic 适配器同语义。
        F05：stop_check 为真时不再发起新一轮空流重试。"""
        assert self._client is not None
        for attempt in range(self.EMPTY_RETRY + 1):
            # round-4：每次真正发 HTTP 前复核停止状态（退避等待期间触发也不重发）
            if stop_check is not None and stop_check():
                raise ChatModelError(
                    "任务已停止（取消/超时/租约失效），不再发起流式调用",
                    retryable=False)
            produced = False
            finish_reason: str | None = None
            try:
                with self._client.stream(
                    "POST",
                    f"{self.base_url.rstrip('/')}/chat/completions",
                    headers={"Authorization": f"Bearer {self.api_key}"},
                    json=self._payload(messages, stream=True),
                ) as resp:
                    if resp.status_code >= 400:
                        # 先读出响应体再判定，否则 resp.text 抛 ResponseNotRead
                        resp.read()
                        self._raise_for(resp)
                    for line in resp.iter_lines():
                        if not line or not line.startswith("data:"):
                            continue
                        payload = line[len("data:"):].strip()
                        if payload == "[DONE]":
                            break
                        chunk = json.loads(payload)
                        choice = (chunk.get("choices") or [{}])[0]
                        if choice.get("finish_reason"):
                            finish_reason = choice["finish_reason"]
                        delta = (choice.get("delta") or {}).get("content")
                        if delta:
                            produced = True
                            yield delta
                if produced:
                    return
                if finish_reason == "length":
                    # 思考型模型 reasoning 计入 max_tokens：预算耗尽时 0-chunk + length，
                    # 重试同样耗尽，明确报错（2026-10-05 实锤）
                    raise ChatModelError(
                        f"输出预算耗尽：max_tokens={self.max_output_tokens} 被模型推理"
                        f"（reasoning）消耗完，流式 0 产出。请调大 AI_CHAT_MAX_OUTPUT_TOKENS",
                        retryable=False,
                    )
                if attempt < self.EMPTY_RETRY:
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
            f"模型流式调用连续 {self.EMPTY_RETRY + 1} 次返回空流（供应商静默失败）",
            retryable=True,
        )

    def stream_with_tools(self, messages: list[ChatMessage],
                          tools: list[ToolDef] | None = None,
                          stop_check: "Callable[[], bool] | None" = None
                          ) -> Iterator[StreamPiece]:
        """带工具声明的流式调用（E-UX 问答真流式）。

        - delta.content 逐段产出 text 分片；
        - tool_calls 按 OpenAI 增量协议（index 聚合 id/name/arguments 分片）
          在流结束的 done 分片一次性给出；
        - 尾部 usage chunk（stream_options.include_usage）可得则随 done 带回；
        - 空流（无文本且无工具调用）允许静默重试——与 stream() 同语义；
          但已产出文本后不得重发（客户端已在拼接），断流即抛可重试错误。
        """
        assert self._client is not None
        for attempt in range(self.EMPTY_RETRY + 1):
            # round-4 同款：每次真正发 HTTP 前复核停止状态
            if stop_check is not None and stop_check():
                raise ChatModelError(
                    "任务已停止（取消/超时/租约失效），不再发起流式调用",
                    retryable=False)
            produced = False
            finish_reason: str | None = None
            usage: Usage | None = None
            acc: dict[int, dict] = {}  # OpenAI 工具调用增量拼装槽位
            try:
                with self._client.stream(
                    "POST",
                    f"{self.base_url.rstrip('/')}/chat/completions",
                    headers={"Authorization": f"Bearer {self.api_key}"},
                    json=self._payload(messages, stream=True, tools=tools),
                ) as resp:
                    if resp.status_code >= 400:
                        resp.read()
                        self._raise_for(resp)
                    for line in resp.iter_lines():
                        if stop_check is not None and stop_check():
                            raise ChatModelError(
                                "任务已停止（流式期间取消/超时/租约接管）",
                                retryable=False)
                        if not line or not line.startswith("data:"):
                            continue
                        payload = line[len("data:"):].strip()
                        if payload == "[DONE]":
                            break
                        chunk = json.loads(payload)
                        if chunk.get("usage"):
                            raw = chunk["usage"]
                            usage = Usage(prompt_tokens=raw.get("prompt_tokens"),
                                          completion_tokens=raw.get("completion_tokens"),
                                          total_tokens=raw.get("total_tokens"))
                        choice = (chunk.get("choices") or [{}])[0]
                        if choice.get("finish_reason"):
                            finish_reason = choice["finish_reason"]
                        delta = choice.get("delta") or {}
                        if delta.get("content"):
                            produced = True
                            yield StreamPiece(kind="text", delta=delta["content"])
                        for tc in delta.get("tool_calls") or []:
                            slot = acc.setdefault(
                                tc.get("index", 0), {"id": "", "name": "", "arguments": ""})
                            if tc.get("id"):
                                slot["id"] = tc["id"]
                            fn = tc.get("function") or {}
                            if fn.get("name"):
                                slot["name"] += fn["name"]
                            if fn.get("arguments"):
                                slot["arguments"] += fn["arguments"]
                tool_calls = tuple(
                    ToolCallRequest(
                        id=slot["id"] or f"call_{i}", name=slot["name"],
                        # 参数分片被供应商截断时半截 JSON 无法解析：置空交给
                        # 流程层的参数校验返回结构化错误（模型可下一轮自纠）
                        arguments=self._safe_json(slot["arguments"]))
                    for i, slot in sorted(acc.items()))
                if produced or tool_calls:
                    yield StreamPiece(kind="done", tool_calls=tool_calls,
                                      finish_reason=finish_reason, usage=usage)
                    return
                if finish_reason == "length":
                    raise ChatModelError(
                        f"输出预算耗尽：max_tokens={self.max_output_tokens} 被模型推理"
                        f"（reasoning）消耗完，流式 0 产出。请调大 AI_CHAT_MAX_OUTPUT_TOKENS",
                        retryable=False,
                    )
                if attempt < self.EMPTY_RETRY:
                    if stop_check is not None and stop_check():
                        raise ChatModelError(
                            "任务已停止（取消/超时/租约失效），不再重试流式调用",
                            retryable=False)
                    time.sleep(0.5 * (attempt + 1))
            except httpx.TimeoutException as exc:
                if produced:
                    # 已产出文本不可重发：明确报错（客户端展示失败态，不假成功）
                    raise ChatModelError(
                        f"模型流式调用中断（已产出部分文本）: {exc}", retryable=True) from exc
                raise ChatModelError(f"模型流式调用超时: {exc}", retryable=True) from exc
            except httpx.HTTPError as exc:
                if produced:
                    raise ChatModelError(
                        f"模型流式调用中断（已产出部分文本）: {exc}", retryable=True) from exc
                raise ChatModelError(f"模型流式调用网络错误: {exc}", retryable=True) from exc
        raise ChatModelError(
            f"模型流式调用连续 {self.EMPTY_RETRY + 1} 次返回空流（供应商静默失败）",
            retryable=True,
        )

    @staticmethod
    def _safe_json(raw: str) -> dict:
        try:
            parsed = json.loads(raw) if raw.strip() else {}
        except json.JSONDecodeError:
            return {}
        return parsed if isinstance(parsed, dict) else {}


@dataclass
class UsageTrackingChatModel:
    """包装器：按任务累计模型用量（R4 返工：任务级隔离，不再跨任务残留）。

    口径（CH12-REWORK 完成条件 5）：
    - 非流式调用有真实 usage → 累加进 tokens 计数，calls_with_usage+1；
    - 流式调用多数供应商不回传 usage → calls_without_usage+1，不编造数值；
    - worker 在每个任务开始时调用 reset_usage()，任务内多次调用累计；
    - completeness：complete=全部调用均有用量；partial=混合；unknown=纯流式。
    """

    inner: ChatModel
    last_usage: Usage | None = None  # 兼容保留：最近一次非流式调用用量
    last_latency_ms: int | None = None
    _prompt_tokens: int = 0
    _completion_tokens: int = 0
    _total_tokens: int = 0
    _calls_with_usage: int = 0
    _calls_without_usage: int = 0

    def name(self) -> str:
        return self.inner.name()

    def reset_usage(self) -> None:
        """任务开始时清零累计（worker 每任务调用一次，保证按任务隔离）。"""
        self.last_usage = None
        self.last_latency_ms = None
        self._prompt_tokens = 0
        self._completion_tokens = 0
        self._total_tokens = 0
        self._calls_with_usage = 0
        self._calls_without_usage = 0

    def task_usage(self) -> dict:
        """本任务累计用量（真实可得口径；不完整时标注 partial/unknown）。"""
        if self._calls_with_usage == 0 and self._calls_without_usage == 0:
            return {"completeness": "unknown", "calls_with_usage": 0,
                    "calls_without_usage": 0}
        completeness = ("unknown" if self._calls_with_usage == 0
                        else "complete" if self._calls_without_usage == 0
                        else "partial")
        usage: dict = {
            "completeness": completeness,
            "calls_with_usage": self._calls_with_usage,
            "calls_without_usage": self._calls_without_usage,
        }
        if self._calls_with_usage > 0:
            usage.update({
                "prompt_tokens": self._prompt_tokens,
                "completion_tokens": self._completion_tokens,
                "total_tokens": self._total_tokens,
            })
        if self.last_latency_ms is not None:
            usage["last_call_latency_ms"] = self.last_latency_ms
        return usage

    def complete(self, messages: list[ChatMessage],
                 tools: list[ToolDef] | None = None,
                 stop_check: "Callable[[], bool] | None" = None) -> ChatCompletion:
        completion = self.inner.complete(messages, tools=tools, stop_check=stop_check)
        self.last_usage = completion.usage
        self.last_latency_ms = completion.latency_ms
        if completion.usage is not None:
            self._calls_with_usage += 1
            self._prompt_tokens += completion.usage.prompt_tokens or 0
            self._completion_tokens += completion.usage.completion_tokens or 0
            self._total_tokens += completion.usage.total_tokens or 0
            # F09：本次调用内部缺失 usage 的重试尝试——计入无用量调用数，
            # 让 partial 语义如实反映"可得用量 ≠ 整任务成本"
            self._calls_without_usage += completion.usage_missing_attempts
        else:
            # 全缺：usage_missing_attempts 已含全部尝试次数；未上报该字段的实现按 1 计
            self._calls_without_usage += max(1, completion.usage_missing_attempts)
        return completion

    def stream(self, messages: list[ChatMessage],
               stop_check: "Callable[[], bool] | None" = None) -> Iterator[str]:
        # 流式不回传 usage（供应商协议限制）：只计数，不编造数值
        self._calls_without_usage += 1
        return self.inner.stream(messages, stop_check=stop_check)

    def stream_with_tools(self, messages: list[ChatMessage],
                          tools: list[ToolDef] | None = None,
                          stop_check: "Callable[[], bool] | None" = None
                          ) -> Iterator[StreamPiece]:
        """流式+工具：done 分片的 usage 可得则计入（OpenAI 兼容通道尾部
        usage chunk 可用）；不可得按无用量调用计数，不编造数值。
        消费中途异常不计数（该次调用未完成，与 complete 失败不计同口径）。"""
        inner_call = getattr(self.inner, "stream_with_tools", None)
        if callable(inner_call):
            pieces = inner_call(messages, tools=tools, stop_check=stop_check)
        else:
            # inner 未实现流式+工具（第三方/测试桩）：非流式委托，观感降级语义不变
            pieces = stream_with_tools_via_complete(self.inner, messages, tools,
                                                    stop_check)
        counted = False
        for piece in pieces:
            if piece.kind == "done" and not counted:
                counted = True
                usage = piece.usage
                if usage is not None:
                    self._calls_with_usage += 1
                    self._prompt_tokens += usage.prompt_tokens or 0
                    self._completion_tokens += usage.completion_tokens or 0
                    self._total_tokens += usage.total_tokens or 0
                else:
                    self._calls_without_usage += 1
            yield piece
        if not counted:
            # inner 流正常结束却未给 done 分片（实现缺陷）：如实记一次无用量调用；
            # 流中途异常经生成器抛出时不经过此处（与 complete 失败不计同口径）
            self._calls_without_usage += 1


def build_chat_model(settings) -> ChatModel:
    """按配置构造模型适配器。fake 用于离线验证；openai_compat/anthropic_compat 用于真实供应商。"""
    if settings.chat_provider == "fake":
        return FakeChatModel()
    if settings.chat_provider == "openai_compat":
        extra_body: dict | None = None
        raw = getattr(settings, "chat_extra_body_json", "") or ""
        if raw.strip():
            try:
                extra_body = json.loads(raw)
            except json.JSONDecodeError as exc:
                raise ChatModelError(f"AI_CHAT_EXTRA_BODY 不是合法 JSON: {exc}") from exc
        return OpenAICompatChatModel(
            base_url=settings.chat_base_url,
            api_key=settings.chat_api_key,
            model=settings.chat_model,
            timeout_seconds=settings.chat_timeout_seconds,
            max_output_tokens=settings.chat_max_output_tokens,
            extra_body=extra_body,
        )
    if settings.chat_provider == "anthropic_compat":
        from app.adapters.anthropic_chat import build_anthropic_chat_model

        return build_anthropic_chat_model(settings)
    raise ChatModelError(f"未知的 Chat 供应商: {settings.chat_provider}")
