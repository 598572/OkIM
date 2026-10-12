"""E1：四种检索方案对照（关键词 / 向量 / 双路 RRF / 双路 RRF+重排）。

口径（计划 §4 E1 / 原 12.4 计划）：
- 候选单位：单路各取 10 个候选单位（切片/消息），片段展开后 RRF 最多保留
  20 个消息 ID；**片段数与消息数分开统计**；
- 指标在消息 ID 层计算：Recall@5/10、MRR@10；每题的获准相关消息集合
  （evidence_ids）预先冻结在题目文件里；
- 没有相关消息集合的题（合理拒答题）单独统计拒答，不进 Recall 分母；
- 重排只能重排已有候选（不补入原候选之外的消息）；生成对照关闭工具补查，
  各方案取前 5 条获准消息生成答案；
- 对照不预设重排必然提升；切片对照（窗口/重叠）使用独立测试索引。
"""

from __future__ import annotations

from typing import Any


# ------------------------------------------------------------ 指标（纯函数）

def recall_at_k(ranked: list[str], relevant: set[str], k: int) -> float:
    if not relevant:
        return 0.0
    return len(set(ranked[:k]) & relevant) / len(relevant)


def mrr_at_k(ranked: list[str], relevant: set[str], k: int) -> float:
    for i, mid in enumerate(ranked[:k], 1):
        if mid in relevant:
            return 1.0 / i
    return 0.0


def evaluate_run(runs: list[dict[str, Any]]) -> dict[str, Any]:
    """runs: [{case_id, ranked_ids, relevant_ids, denied}] → 汇总指标。

    无相关集合的题（denied=True）单独计数，不进 Recall/MRR 分母。
    """
    scored = [r for r in runs if r.get("relevant_ids") and not r.get("denied")]
    denied = [r for r in runs if r.get("denied") or not r.get("relevant_ids")]
    out: dict[str, Any] = {
        "scored_cases": len(scored),
        "denied_cases": len(denied),
        "recall@5": round(sum(recall_at_k(r["ranked_ids"], set(r["relevant_ids"]), 5)
                              for r in scored) / len(scored), 4) if scored else None,
        "recall@10": round(sum(recall_at_k(r["ranked_ids"], set(r["relevant_ids"]), 10)
                               for r in scored) / len(scored), 4) if scored else None,
        "mrr@10": round(sum(mrr_at_k(r["ranked_ids"], set(r["relevant_ids"]), 10)
                            for r in scored) / len(scored), 4) if scored else None,
    }
    return out


# ------------------------------------------------------------ 切片（片段展开）

def slice_messages(messages: list[dict[str, Any]], *, window: int,
                   overlap: int) -> list[dict[str, Any]]:
    """按窗口+重叠切片段（候选单位）。每个片段记录其展开后的消息 ID。"""
    chunks: list[dict[str, Any]] = []
    step = max(1, window - overlap)
    for start in range(0, len(messages), step):
        part = messages[start:start + window]
        if part:
            chunks.append({
                "chunk_id": f"chunk-{start}",
                "msg_ids": [str(m.get("msgId")) for m in part],
                "text": "\n".join(str(m.get("msgContent") or "") for m in part),
            })
        if start + window >= len(messages):
            break
    return chunks


def expand_chunks_to_messages(ranked_chunks: list[dict[str, Any]],
                              max_messages: int = 20) -> list[str]:
    """片段排序展开为消息 ID 序列（去重，最多 max_messages 条）。"""
    out: list[str] = []
    for ch in ranked_chunks:
        for mid in ch.get("msg_ids", []):
            if mid not in out:
                out.append(mid)
            if len(out) >= max_messages:
                return out
    return out


# ------------------------------------------------------------ 单方案对照执行

def compare_schemes(scheme_outputs: dict[str, list[dict[str, Any]]]) -> dict[str, Any]:
    """scheme_outputs: 方案名 → 每题 {case_id, ranked_ids, relevant_ids, denied}。

    返回各方案指标 + 排名对比（每题相关消息的最佳排名变化），供报告引用。
    """
    report: dict[str, Any] = {}
    for name, runs in scheme_outputs.items():
        report[name] = evaluate_run(runs)
    # 逐题 RRF vs RRF+重排 的 Recall@5 变化（不预设重排必然提升）
    if "rrf" in scheme_outputs and "rrf+rerank" in scheme_outputs:
        by_id_a = {r["case_id"]: r for r in scheme_outputs["rrf"]}
        by_id_b = {r["case_id"]: r for r in scheme_outputs["rrf+rerank"]}
        delta = []
        for cid, ra in by_id_a.items():
            rb = by_id_b.get(cid)
            if not rb or not ra.get("relevant_ids") or ra.get("denied"):
                continue
            rel = set(ra["relevant_ids"])
            d = recall_at_k(rb["ranked_ids"], rel, 5) - recall_at_k(ra["ranked_ids"], rel, 5)
            delta.append({"case_id": cid, "recall@5_delta": round(d, 4)})
        report["rerank_delta_recall@5"] = delta
    return report
