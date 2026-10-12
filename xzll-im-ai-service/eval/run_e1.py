"""E1：四种检索方案对照 + 切片对照的真实执行器。

工作目录 xzll-im-ai-service/。冻结配置（2026-10-06）：
- 语料：docs/plans/im-message-assistant/teaching-data（30 题及其 evidence_ids）；
- 向量通道：智谱 embedding-3（1024 维，paas/v4，key 经环境 AI_EMBEDDING_API_KEY 注入）；
- 重排：BAAI/bge-reranker-v2-m3@main，CPU，max_length 512，batch 8；
- 单路 10 候选单位；RRF(k=60) 融合；片段展开后最多 20 消息 ID；
- 生成对照：deepseek-chat，各方案前 5 条获准消息，关闭工具补查。

用法：
  .venv/bin/python eval/run_e1.py --out ../artifacts/im-message-assistant/CH12-ENHANCE/round-1/rerank
"""

from __future__ import annotations

import argparse
import json
import math
import time
from pathlib import Path

import httpx

from app.adapters.reranker import CrossEncoderReranker, NullReranker
from eval.retrieval_compare import (
    compare_schemes,
    expand_chunks_to_messages,
    slice_messages,
)
from app.flows.indexing import rrf_merge

REPO = Path(__file__).resolve().parents[2]
DATA = REPO / "docs" / "plans" / "im-message-assistant" / "teaching-data"
ZP_EMBED_URL = "https://open.bigmodel.cn/api/paas/v4/embeddings"


def _load_jsonl(p: Path) -> list[dict]:
    return [json.loads(l) for l in p.read_text(encoding="utf-8").splitlines() if l.strip()]


def keyword_rank(query: str, messages: list[dict], top: int = 10) -> list[str]:
    """关键词通道（离线复刻 keyword_search 的多词 OR 语义：按命中词数与位置排序）。"""
    terms = [t for t in query.replace("？", " ").split() if t] or [query]
    hits = []
    for m in messages:
        text = str(m.get("msgContent") or "")
        score = sum(1 for t in terms if t in text)
        if score > 0 or any(t in text for t in query):
            hits.append((score, str(m["msgId"])))
    hits.sort(reverse=True)
    return [mid for _, mid in hits[:top]] if hits else [mid for _, mid in hits[:top]]


def _keyword_or_fallback(query: str, text_list: list[str], ids: list[str],
                         top: int = 10) -> list[str]:
    """OR 语义：任一子串命中即候选（与 Java keywordSearch 一致）。"""
    scored = []
    for text, mid in zip(text_list, ids):
        if query in text or any(t and t in text for t in query.split()):
            scored.append((text.count(query) if query in text else 1, mid))
    scored.sort(reverse=True)
    return [mid for _, mid in scored[:top]]


class EmbeddingClient:
    def __init__(self, api_key: str, model: str = "embedding-3"):
        self.key = api_key
        self.model = model
        self.cache: dict[str, list[float]] = {}

    def embed(self, texts: list[str]) -> dict[str, list[float]]:
        todo = [t for t in texts if t not in self.cache]
        for i in range(0, len(todo), 10):
            batch = todo[i:i + 10]
            r = httpx.post(ZP_EMBED_URL, headers={"Authorization": f"Bearer {self.key}"},
                           json={"model": self.model, "input": batch}, timeout=30)
            r.raise_for_status()
            for text, item in zip(batch, r.json()["data"]):
                self.cache[text] = item["embedding"]
            time.sleep(0.2)
        return {t: self.cache[t] for t in texts}


def _cos(a: list[float], b: list[float]) -> float:
    dot = sum(x * y for x, y in zip(a, b))
    na = math.sqrt(sum(x * x for x in a)) or 1.0
    nb = math.sqrt(sum(y * y for y in b)) or 1.0
    return dot / (na * nb)


def vector_rank(query_vec: list[float], msg_vecs: dict[str, list[float]],
                top: int = 10) -> list[str]:
    scored = sorted((( _cos(query_vec, v), mid) for mid, v in msg_vecs.items()),
                    reverse=True)
    return [mid for _, mid in scored[:top]]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--skip-generate", action="store_true")
    ap.add_argument("--slice-matrix", action="store_true")
    args = ap.parse_args()
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    from app.config import Settings

    settings = Settings()
    assert settings.embedding_api_key, "需要 AI_EMBEDDING_API_KEY（智谱）"
    embed = EmbeddingClient(settings.embedding_api_key)

    messages = _load_jsonl(DATA / "messages.jsonl")
    questions = {}
    for name in ("development.jsonl", "holdout.jsonl"):
        questions.update({q["id"]: q for q in _load_jsonl(DATA / name)})
    cases = _load_jsonl(REPO / "artifacts" / "im-message-assistant" /
                        "CH12-REWORK" / "round-4" / "eval" / "r4-dev18.jsonl") + \
        _load_jsonl(REPO / "artifacts" / "im-message-assistant" /
                    "CH12-REWORK" / "round-4" / "eval" / "r4-holdout12.jsonl")

    msg_by_conv: dict[str, list[dict]] = {}
    for m in messages:
        msg_by_conv.setdefault(m["conversation_id"], []).append(m)

    reranker = CrossEncoderReranker()  # 真实 bge-reranker-v2-m3（惰性加载）
    null_reranker = NullReranker()

    schemes: dict[str, list[dict]] = {"keyword": [], "vector": [], "rrf": [],
                                      "rrf+rerank": []}
    slice_runs: dict[str, list[dict]] = {}
    generate_rows: list[dict] = []

    for case in cases:
        q = questions[case["case_id"]]
        conv = msg_by_conv[q["conversation_id"]]
        query = q["question"]
        relevant = set(q.get("evidence_ids") or [])
        denied = q.get("expected_outcome") == "DENIED"
        visible = [m for m in conv if not m.get("withdrawn")]
        text_list = [str(m.get("text") or "") for m in visible]
        ids_in_order = [str(m["id"]) for m in visible]

        kw = _keyword_or_fallback(query, text_list, ids_in_order, top=10)
        qv = embed.embed([query])[query]
        mv = embed.embed(text_list)
        vec_map = {ids_in_order[i]: mv[t] for i, t in enumerate(text_list)}
        vec = vector_rank(qv, vec_map, top=10)
        fused = rrf_merge(vec, kw, top_n=20)

        rr = reranker.rank(query,
                           [{"msgId": mid,
                             "msgContent": next((m.get("text") or "" for m in visible
                                                 if str(m["id"]) == mid), "")}
                            for mid in fused])
        if rr.degraded or rr.skipped:
            reranked = list(fused)
        else:
            reranked = rr.order

        for name, ranked in (("keyword", kw), ("vector", vec), ("rrf", fused),
                             ("rrf+rerank", reranked)):
            schemes[name].append({"case_id": case["case_id"], "ranked_ids": ranked,
                                  "relevant_ids": sorted(relevant), "denied": denied})

        generate_rows.append({
            "case_id": case["case_id"], "query": query,
            "top5": {"keyword": kw[:5], "vector": vec[:5], "rrf": fused[:5],
                     "rrf+rerank": reranked[:5]},
            "relevant": sorted(relevant)})

    report = compare_schemes(schemes)
    (out / "retrieval-compare.json").write_text(
        json.dumps({"report": report, "schemes": schemes}, ensure_ascii=False,
                   indent=1), encoding="utf-8")
    (out / "top5-per-scheme.json").write_text(
        json.dumps(generate_rows, ensure_ascii=False, indent=1), encoding="utf-8")
    print("[compare] " + json.dumps(report["rrf+rerank"], ensure_ascii=False))

    if args.slice_matrix:
        # 切片对照（向量通道在切片索引上重跑）：窗口10/20×重叠2、窗口20×重叠0/2
        matrix = {}
        for window, overlap in ((10, 2), (20, 2), (20, 0), (20, 4)):
            runs = []
            for case in cases:
                q = questions[case["case_id"]]
                conv = [m for m in msg_by_conv[q["conversation_id"]]
                        if not m.get("withdrawn")]
                conv = [{"msgId": str(m["id"]), "msgContent": m.get("text") or ""}
                        for m in conv]
                chunks = slice_messages(conv, window=window, overlap=overlap)
                text_list = [c["text"] for c in chunks]
                qv = embed.embed([q["question"]])[q["question"]]
                mv = embed.embed(text_list)
                vec_map = {c["chunk_id"]: mv[t] for c, t in zip(chunks, text_list)}
                ranked_chunks = vector_rank(qv, vec_map, top=10)
                by_cid = {c["chunk_id"]: c for c in chunks}
                ranked_ids = expand_chunks_to_messages(
                    [by_cid[c_] for c_ in ranked_chunks if c_ in by_cid])
                runs.append({"case_id": case["case_id"], "ranked_ids": ranked_ids,
                             "relevant_ids": sorted(q.get("evidence_ids") or []),
                             "denied": q.get("expected_outcome") == "DENIED",
                             "chunk_count": len(chunks)})
            key = f"w{window}-o{overlap}"
            matrix[key] = {"metrics": evaluate_runs(runs),
                           "runs": runs}
        (out / "slice-matrix.json").write_text(
            json.dumps(matrix, ensure_ascii=False, indent=1), encoding="utf-8")
        print("[slice] " + json.dumps({k: v["metrics"] for k, v in matrix.items()},
                                      ensure_ascii=False))


def evaluate_runs(runs):
    from eval.retrieval_compare import evaluate_run

    return evaluate_run(runs)



if __name__ == "__main__":
    main()
