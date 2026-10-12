"""指定范围总结流程（开发方案 §6.1，A 批）。

确定性步骤直接写程序，流程编排用 LangGraph：
fetch（分页取全量授权文本）→ segment（按连续讨论分段）→ summarize（逐段小结，
循环）→ merge（流式合并为最终总结）→ finalize。

硬规则：
- 范围内消息超过上限：明确 RANGE_TOO_LARGE，不静默截断；
- 空范围：明确返回“没有可总结消息”，不编造内容；
- 总结不经过检索 Top-K（那是 B 批问答流程的事）；
- 输出要求每条要点带依据消息 ID；不能按“最后一句话”机械覆盖之前结论。
"""

from __future__ import annotations

import operator
from typing import Annotated, Any, TypedDict

from langgraph.graph import END, START, StateGraph

from app.adapters.chat import ChatModel, ChatMessage, ChatModelError
from app.flows.base import Deadline, EventEmitter, FlowError, build_stop_check
from app.flows.citation_hygiene import strip_unmapped_citations

PROMPT_VERSION = "summary-v2"
SEGMENT_GAP_MS = 2 * 60 * 60 * 1000      # 超过 2 小时视为新的连续讨论
SEGMENT_MAX_CHARS = 2500  # 6000字段的段prompt会触发供应商风控空流（2026-10-05 群总结实测），缩小段预算绕开                 # 单段输入字符预算（工程默认值，可调需记录对照）
PAGE_LIMIT = 100

SYSTEM_PROMPT = "你是IM消息总结器。只依据给出的消息内容总结，不添加没有依据的内容，不使用任何外部知识。"


class SummaryState(TypedDict):
    task_id: str
    request: dict[str, Any]
    ctx: Any                      # FlowContext，非序列化对象随状态在内存传递
    messages: list[dict[str, Any]]
    registry: dict[str, Any]
    empty_range: bool
    segments: list[list[dict[str, Any]]]
    seg_index: int
    seg_summaries: Annotated[list[str], operator.add]
    final_text: str
    # 合并降级标记（供应商空流时用段小结兜底，留痕可观测）
    merge_degraded: bool


class FlowContext:
    def __init__(self, *, model: ChatModel, java, events: EventEmitter,
                 deadline: Deadline, max_messages: int,
                 renew_lease=None, renew_interval_seconds: float = 10.0,
                 stop=None, tracer=None) -> None:
        self.model = model
        self.stop = stop  # ExecutionGate（F05）：worker 注入，适配器重试共用停止源
        self.java = java
        self.events = events
        self.deadline = deadline
        self.max_messages = max_messages
        self.tracer = tracer  # E3：可选过程追踪
        # 租约续期：多 worker 部署下防双跑（方案 §5.1）。失败=租约已被接管，流程必须停止。
        self._renew = renew_lease
        self.renew_interval_seconds = renew_interval_seconds
        self._last_renew = 0.0

    def renew_lease(self) -> None:
        import time

        if self._renew is None:
            return
        now = time.monotonic()
        if now - self._last_renew < self.renew_interval_seconds:
            return
        self._last_renew = now
        if not self._renew():
            raise FlowError("LEASE_LOST", "租约已被其他执行器接管，本代次停止", retryable=False)


def segment_messages(messages: list[dict[str, Any]]) -> list[list[dict[str, Any]]]:
    """按时间间隔与字符预算切成连续讨论段（纯函数，可单测）。"""
    segments: list[list[dict[str, Any]]] = []
    current: list[dict[str, Any]] = []
    current_chars = 0
    last_ts: int | None = None
    for m in messages:
        ts = int(m.get("msgCreateTime") or 0)
        chars = len(m.get("msgContent") or "")
        new_segment = (
            (last_ts is not None and ts - last_ts > SEGMENT_GAP_MS)
            or (current and current_chars + chars > SEGMENT_MAX_CHARS)
        )
        if new_segment:
            segments.append(current)
            current, current_chars = [], 0
        current.append(m)
        current_chars += chars
        last_ts = ts
    if current:
        segments.append(current)
    return segments


def _format_message(m: dict[str, Any]) -> str:
    nickname = m.get("fromNickname") or m.get("fromUserId") or "?"
    content = (m.get("msgContent") or "").replace("\n", " ")
    return f"[msg:{m['msgId']}] {nickname}: {content}"


# ---------------------------------------------------------------- LangGraph 节点


def node_fetch(state: SummaryState) -> dict[str, Any]:
    ctx: FlowContext = state["ctx"]
    ctx.deadline.check()
    messages, registry = ctx.java.fetch_all_within_task(
        task_id=state["task_id"], limit=PAGE_LIMIT, hard_cap=ctx.max_messages
    )
    registry = {
        **registry,
        "range_start_ms": state["request"].get("rangeStartMs"),
        "range_end_ms": state["request"].get("rangeEndMs"),
        "prompt_version": PROMPT_VERSION,
    }
    return {"messages": messages, "registry": registry, "empty_range": not messages}


def route_after_fetch(state: SummaryState) -> str:
    return "empty" if state["empty_range"] else "segment"


def node_empty_result(state: SummaryState) -> dict[str, Any]:
    ctx: FlowContext = state["ctx"]
    registry = {
        "message_ids": [], "text_count": 0, "non_text_count": 0,
        "range_start_ms": state["request"].get("rangeStartMs"),
        "range_end_ms": state["request"].get("rangeEndMs"),
        "prompt_version": PROMPT_VERSION,
    }
    ctx.events.text_delta("指定范围内没有可总结的消息。")
    result = {"summary": "指定范围内没有可总结的消息。", "empty": True, "inputs": registry}
    ctx.events.emit("result", {"result": result})
    return {"final_text": result["summary"], "registry": registry, "empty_range": True}


def node_segment(state: SummaryState) -> dict[str, Any]:
    state["ctx"].events.status("SEGMENTING")
    return {"segments": segment_messages(state["messages"]), "seg_index": 0}


def node_summarize_segment(state: SummaryState) -> dict[str, Any]:
    ctx: FlowContext = state["ctx"]
    ctx.deadline.check()
    ctx.renew_lease()
    if ctx.events.is_cancelled():
        raise FlowError("CANCELLED", "任务已取消", retryable=False)
    idx = state["seg_index"]
    seg = state["segments"][idx]
    lines = "\n".join(_format_message(m) for m in seg)
    user = (f"以下是同一时间段的连续讨论（第{idx + 1}/{len(state['segments'])}段），"
            f"请总结本段要点：\n{lines}")
    completion = ctx.model.complete(
        [ChatMessage(role="system", content=SYSTEM_PROMPT),
         ChatMessage(role="user", content=user)],
        stop_check=build_stop_check(ctx),
    )
    ctx.events.status(f"SEGMENT_SUMMARIZED:{idx + 1}/{len(state['segments'])}")
    return {"seg_summaries": [completion.text], "seg_index": idx + 1}


def route_after_segment(state: SummaryState) -> str:
    if state["seg_index"] < len(state["segments"]):
        return "summarize_segment"
    return "merge"


def node_merge(state: SummaryState) -> dict[str, Any]:
    ctx: FlowContext = state["ctx"]
    ctx.deadline.check()
    ctx.events.status("MERGING")
    parts = "\n\n".join(
        f"【段落{i + 1}小结】{s}" for i, s in enumerate(state["seg_summaries"])
    )
    # 降级兜底用：只拼非空段（空段小结是供应商空响应的残渣，拼进去产出不可用）
    usable_parts = "\n\n".join(
        f"【段落{i + 1}小结】{s}"
        for i, s in enumerate(state["seg_summaries"]) if s and s.strip()
    )
    user = (
        "请把以下各段小结合并为一份最终总结。要求：\n"
        "1. 按小节组织：已确认事项、提议、变更、承诺、已完成、待确认（无内容的节省略）；\n"
        "2. 每条要点末尾标注依据消息ID，格式 [msg:ID]；\n"
        "3. 只能使用输入中出现的 [msg:ID]，禁止使用段落编号或编造的 ID，"
        "无法对应到具体消息的要点不要加标注；\n"
        "4. 结论冲突时以时间靠后的明确决定为准；最后一句话只有构成明确决定时才覆盖先前结论；\n"
        "5. 不添加消息里没有的内容。\n\n"
        f"{parts}"
    )
    pieces: list[str] = []
    try:
        for delta in ctx.model.stream(
            [ChatMessage(role="system", content=SYSTEM_PROMPT),
             ChatMessage(role="user", content=user)],
            stop_check=build_stop_check(ctx),
        ):
            ctx.deadline.check()
            if ctx.events.is_cancelled():
                raise FlowError("CANCELLED", "任务已取消", retryable=False)
            if delta:
                pieces.append(delta)
                if not ctx.events.text_delta(delta):
                    raise FlowError("CANCELLED", "任务已取消（事件写入失败）", retryable=False)
    except ChatModelError as exc:
        # 流式合并失败（供应商空流/限流）：有段小结兜底就不让任务失败——
        # 2026-10-05 生产实录，智谱/DeepSeek 对 merge 类 prompt 稳定空流。
        if not any(x and x.strip() for x in state["seg_summaries"]):
            raise  # 无任何可用段小结，降级无从谈起，按原错误上抛
        ctx.events.emit("degraded", {"stage": "merge", "reason": str(exc)[:120]})
        ctx.renew_lease()
        return {"final_text": usable_parts, "merge_degraded": True}
    if not pieces:
        # 空流不抛错但也没产出：同样降级到段小结拼接（留痕，不静默假装成功）
        if any(x and x.strip() for x in state["seg_summaries"]):
            ctx.events.emit("degraded", {"stage": "merge", "reason": "empty stream"})
            ctx.renew_lease()
            return {"final_text": usable_parts, "merge_degraded": True}
    ctx.renew_lease()
    return {"final_text": "".join(pieces)}


def node_finalize(state: SummaryState) -> dict[str, Any]:
    ctx: FlowContext = state["ctx"]
    # 引用卫生（round-3 收尾）：正文里不可回查的 [msg:ID]（幻觉段落号等）
    # 按来源集合剔除——总结引用必须能映射回输入消息
    source_ids = {str(m["msgId"]) for m in state.get("messages") or []}
    final_text, removed = strip_unmapped_citations(state.get("final_text", ""), source_ids)
    if removed:
        ctx.events.status(f"UNMAPPED_CITATIONS_STRIPPED:{len(removed)}")
    registry = dict(state["registry"])
    registry["segment_count"] = len(state["segments"])
    if state.get("merge_degraded"):
        registry["merge_degraded"] = True
    result = {"summary": final_text, "empty": state["empty_range"],
              "inputs": registry}
    ctx.events.emit("result", {"result": result})
    # final_text/registry 都写回 state：run_summary_flow 的返回组装读的是 state
    # （此前只回写 registry，返回值拿到的是未净化文本——r3c 评测 Q23 抓出）
    return {"final_text": final_text, "registry": registry}


def build_graph():
    g = StateGraph(SummaryState)
    g.add_node("fetch", node_fetch)
    g.add_node("empty", node_empty_result)
    g.add_node("segment", node_segment)
    g.add_node("summarize_segment", node_summarize_segment)
    g.add_node("merge", node_merge)
    g.add_node("finalize", node_finalize)
    g.add_edge(START, "fetch")
    g.add_conditional_edges("fetch", route_after_fetch,
                            {"segment": "segment", "empty": "empty"})
    g.add_edge("empty", END)
    g.add_edge("segment", "summarize_segment")
    g.add_conditional_edges("summarize_segment", route_after_segment,
                            {"summarize_segment": "summarize_segment", "merge": "merge"})
    g.add_edge("merge", "finalize")
    g.add_edge("finalize", END)
    return g.compile()


_GRAPH = build_graph()


def run_summary_flow(*, task_id: str, request: dict[str, Any], ctx: FlowContext) -> dict[str, Any]:
    """执行总结流程（单次 invoke）。返回最终 result；失败以 FlowError 表达。

    recursion_limit 与消息上限联动：最坏情况每条消息自成一段（稀疏长对话），
    每段约 2 个图步；不设联动会把合法范围任务压成 GraphRecursionError。
    """
    ctx.events.status("FETCHING")
    state: SummaryState = _GRAPH.invoke(
        {"task_id": task_id, "request": request, "ctx": ctx,
         "messages": [], "registry": {}, "empty_range": False,
         "segments": [], "seg_index": 0, "seg_summaries": [], "final_text": ""},
        config={"recursion_limit": ctx.max_messages * 2 + 50},
    )
    registry = dict(state.get("registry") or {})
    registry["segment_count"] = len(state.get("segments") or [])
    return {"summary": state.get("final_text", ""), "empty": state.get("empty_range", False),
            "inputs": registry}
