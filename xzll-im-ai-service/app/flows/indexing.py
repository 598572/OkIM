"""消息索引与检索（B 批）：分块、融合排序、RRF。

分块基线（开发方案 §6.2，工程默认值，变更需记录与原基线对照）：
- 按会话内相邻文本组织片段，默认每片段最多 20 条或 1200 个模型 Token，重叠 2 条；
- 超长单条按 Token 再切分，不跨会话拼接；
- Token 估算用字符数的保守代理（1 Token ≈ 1 汉字），估算器集中一处便于替换。
"""

from __future__ import annotations

from typing import Any

CHUNK_MAX_MESSAGES = 20
CHUNK_MAX_TOKENS = 1200
CHUNK_OVERLAP = 2


def estimate_tokens(text: str) -> int:
    """保守估算：按字符数计（对中文近似 1:1，对英文偏保守高估）。"""
    return max(1, len(text))


def chunk_messages(messages: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """把升序文本消息切成可独立理解的片段（纯函数，可单测）。

    返回片段：{msg_ids, msg_ids_all, times, text, version}
    - msg_ids：本片段首次覆盖的消息 ID；msg_ids_all：含与上一片段重叠部分（溯源用）；
    - 每条消息头部标注 [msg:ID]，使片段自含溯源锚点。
    """
    def render(msgs: list[dict[str, Any]]) -> str:
        lines = []
        for m in msgs:
            nickname = m.get("fromNickname") or m.get("fromUserId") or "?"
            content = (m.get("msgContent") or "").replace("\n", " ")
            lines.append(f"[msg:{m['msgId']}] {nickname}: {content}")
        return "\n".join(lines)

    def make_chunk(msgs: list[dict[str, Any]], carry_ids: list[str]) -> dict[str, Any]:
        # msg_ids 只记本片段首次覆盖的消息（重叠部分已在上一片段覆盖，溯源用 msg_ids_all）
        new_ids = [str(m["msgId"]) for m in msgs if str(m["msgId"]) not in carry_ids]
        return {
            "msg_ids": new_ids,
            "msg_ids_all": carry_ids + [str(m["msgId"]) for m in msgs],
            "times": [int(m.get("msgCreateTime") or 0) for m in msgs],
            "text": render(msgs),
            "version": max((int(m.get("version") or 1) for m in msgs), default=1),
        }

    chunks: list[dict[str, Any]] = []
    current: list[dict[str, Any]] = []
    current_tokens = 0
    carry_ids: list[str] = []
    dirty = False  # current 是否含未落片段的新消息（防止结尾重复输出重叠段）

    def flush() -> None:
        nonlocal current, current_tokens, carry_ids, dirty
        if current and dirty:
            chunks.append(make_chunk(current, carry_ids))
            dirty = False
        if current:
            overlap = current[-CHUNK_OVERLAP:] if CHUNK_OVERLAP else []
            carry_ids = [str(m["msgId"]) for m in overlap]
            current = list(overlap)
            current_tokens = sum(estimate_tokens(m.get("msgContent") or "") for m in current)
        else:
            carry_ids = []

    for m in messages:
        tokens = estimate_tokens(m.get("msgContent") or "")
        if tokens > CHUNK_MAX_TOKENS:
            flush()
            # 超长单条按 Token 再切分（同一条消息内部分段，共享 msgId 溯源）
            content = m.get("msgContent") or ""
            budget = CHUNK_MAX_TOKENS - 32  # 留出头部标注预算
            parts = [dict(m, msgContent=content[i:i + budget])
                     for i in range(0, len(content), budget)]
            for part in parts:
                chunks.append(make_chunk([part], []))
            carry_ids = []
            continue
        if current and (
            len(current) >= CHUNK_MAX_MESSAGES or current_tokens + tokens > CHUNK_MAX_TOKENS
        ):
            flush()
        current.append(m)
        current_tokens += tokens
        dirty = True
    flush()
    return chunks


def rrf_merge(*ranked_lists: list[str], k: int = 60, top_n: int = 10) -> list[str]:
    """Reciprocal Rank Fusion：多路检索候选按排名融合去重（常数 60 为工程默认值）。

    不比较不同检索器的原始分数，只用各自排名。返回融合后的 top_n 个 ID。
    """
    scores: dict[str, float] = {}
    for ranked in ranked_lists:
        for rank, item in enumerate(ranked):
            scores[item] = scores.get(item, 0.0) + 1.0 / (k + rank + 1)
    ordered = sorted(scores.items(), key=lambda kv: (-kv[1], kv[0]))
    return [item for item, _ in ordered[:top_n]]
