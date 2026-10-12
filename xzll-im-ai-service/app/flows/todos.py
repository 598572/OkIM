"""待办候选提取流程（C 批，开发方案 §6.3）。

从授权消息生成结构化草稿（draftId/item/负责人依据/期限/原消息依据）：
- 没有负责人和期限就不补写（空值）；
- "我"按消息发送者解释，不能把所有承诺归给提问人；
- Python 不提供直接创建待办的模型工具——落库只能由用户在面板确认后由 Java 执行；
- 模型输出按 JSON 解析；解析失败按空候选处理并说明，不编造。
"""

from __future__ import annotations

import hashlib
import json
from typing import Any

from app.adapters.chat import ChatModel, ChatMessage
from app.flows.base import Deadline, EventEmitter, FlowError, build_stop_check

PROMPT_VERSION = "todos-v1"


class TodosContext:
    def __init__(self, *, model: ChatModel, java, events: EventEmitter,
                 deadline: Deadline, max_messages: int, stop=None,
                 tracer=None) -> None:
        self.model = model
        self.stop = stop  # ExecutionGate（F05）：worker 注入，适配器重试共用停止源
        self.java = java
        self.events = events
        self.deadline = deadline
        self.max_messages = max_messages
        self.tracer = tracer  # E3：可选过程追踪


SYSTEM_PROMPT = (
    "你是IM待办提取器。只依据给出的消息原文，提取与用户相关的待办候选，"
    "输出 JSON 数组，每项字段：item（事项）、owner_evidence（负责人依据的原文，"
    "没有明确负责人则 null）、deadline（ISO8601 或 null，原文没有明确期限就 null）、"
    "evidence_msg_id（依据消息ID，取自 [msg:ID] 标注）。\n"
    "规则：\n"
    "1. “我”指消息发送者本人，不能把别人的承诺归给提问人；\n"
    "2. 已完成的事不算待办；别人提出但当事人尚未承诺的，可列为候选并在依据里说明；\n"
    "3. 不编造消息里没有的负责人或期限。只输出 JSON 数组，不要输出其他文字。"
)
# 注：round-3 曾试过 v2 强归属规则（"与提问人无关的他人事项不得列为候选"）——
# 真机实证误杀提问人自己的承诺（2026-10-06「我周五前买好登山保险」未提取）且
# 评测归属 FAIL 未消除，已回退 v1 语义。round-4 也撤销了"deadline 与来源同年"
# 的 Python 兜底（误删合法跨年期限）——错误年份归模型质量判分处理。


def draft_id(item: str, evidence_msg_id: str | None) -> str:
    payload = f"{item}|{evidence_msg_id or ''}"
    return hashlib.sha1(payload.encode("utf-8")).hexdigest()[:24]


def parse_drafts(text: str) -> list[dict[str, Any]]:
    """解析模型输出的 JSON 数组；失败返回空（不编造）。"""
    start = text.find("[")
    end = text.rfind("]")
    if start == -1 or end <= start:
        return []
    try:
        raw = json.loads(text[start:end + 1])
    except json.JSONDecodeError:
        return []
    drafts: list[dict[str, Any]] = []
    for entry in raw if isinstance(raw, list) else []:
        if not isinstance(entry, dict):
            continue
        item = str(entry.get("item") or "").strip()
        if not item:
            continue
        evidence = entry.get("evidence_msg_id")
        drafts.append({
            "item": item[:500],
            "owner_evidence": (str(entry["owner_evidence"])
                               if entry.get("owner_evidence") not in (None, "") else None),
            "deadline": entry.get("deadline") if entry.get("deadline") not in ("", "null") else None,
            "evidence_msg_id": str(evidence) if evidence else None,
        })
    return drafts[:20]


def run_todos_flow(*, task_id: str, request: dict[str, Any], ctx: TodosContext) -> dict[str, Any]:
    ctx.events.status("FETCHING")
    ctx.deadline.check()
    messages, registry = ctx.java.fetch_all_within_task(
        task_id=task_id, limit=100, hard_cap=ctx.max_messages)
    registry = {**registry, "range_start_ms": request.get("rangeStartMs"),
                "range_end_ms": request.get("rangeEndMs"),
                "prompt_version": PROMPT_VERSION}
    if not messages:
        result = {"drafts": [], "empty": True, "note": "指定范围内没有可提取的消息",
                  "inputs": registry}
        ctx.events.emit("result", {"result": result})
        return result

    ctx.events.status("EXTRACTING")
    # 分批提取：大群全量 prompt 会被供应商静默拦截（2026-10-05 实测 174 条全量
    # 稳定空响应，智谱/DeepSeek 同），按 60 条/批切分后逐批提取再合并候选——
    # 与 summary 的分段子化同构。
    batch_size = 60
    batches = [messages[i:i + batch_size]
               for i in range(0, len(messages), batch_size)] or [[]]
    drafts = []
    for bi, batch in enumerate(batches):
        ctx.events.status(f"EXTRACTING:{bi + 1}/{len(batches)}")
        lines = []
        for m in batch:
            nickname = m.get("fromNickname") or m.get("fromUserId") or "?"
            content = (m.get("msgContent") or "").replace("\n", " ")
            lines.append(f"[msg:{m['msgId']}] {nickname}: {content}")
        user = (f"【待办归属人（提问人）】{request.get('actorId', '')}\n"
                f"【消息原文】\n" + "\n".join(lines))
        completion = ctx.model.complete(
            [ChatMessage(role="system", content=SYSTEM_PROMPT),
             ChatMessage(role="user", content=user)],
            stop_check=build_stop_check(ctx))
        ctx.deadline.check()
        for entry in parse_drafts(completion.text):
            did = draft_id(entry["item"], entry.get("evidence_msg_id"))
            drafts.append({"draft_id": did, **entry})
    # round-4：撤销"deadline 与来源消息同年"兜底——该启发式会误删原文明示的
    # 合法跨年期限（如 12 月底约定次年 1 月交付），且 UTC/本地时区跨年也会误判；
    # 错误年份属模型质量问题，归判分处理，不在实现层用错误启发式掩盖
    result = {
        "drafts": drafts,
        "empty": not drafts,
        "note": None if drafts else "模型未给出可解析的候选或范围内没有待办",
        "inputs": registry,
    }
    ctx.events.emit("result", {"result": result})
    return result
