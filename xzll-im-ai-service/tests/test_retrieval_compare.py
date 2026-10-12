"""E1：对照指标与切片纯函数测试。"""

from __future__ import annotations

import pytest

from eval.retrieval_compare import (
    compare_schemes,
    evaluate_run,
    expand_chunks_to_messages,
    mrr_at_k,
    recall_at_k,
    slice_messages,
)


class TestMetrics:
    def test_recall(self):
        assert recall_at_k(["a", "b", "c"], {"a", "c"}, 2) == 0.5
        assert recall_at_k(["a", "b"], {"a", "b"}, 5) == 1.0
        assert recall_at_k([], set(), 5) == 0.0

    def test_mrr(self):
        assert mrr_at_k(["x", "a"], {"a"}, 5) == 0.5
        assert mrr_at_k(["a", "x"], {"a"}, 5) == 1.0
        assert mrr_at_k(["x", "y"], {"a"}, 10) == 0.0

    def test_denied_not_in_denominator(self):
        runs = [
            {"case_id": "Q1", "ranked_ids": ["a"], "relevant_ids": ["a"]},
            {"case_id": "Q2", "ranked_ids": [], "relevant_ids": [], "denied": True},
        ]
        r = evaluate_run(runs)
        assert r["scored_cases"] == 1 and r["denied_cases"] == 1
        assert r["recall@5"] == 1.0


class TestSlice:
    def test_window_overlap(self):
        msgs = [{"msgId": f"m{i}", "msgContent": f"内容{i}"} for i in range(25)]
        chunks = slice_messages(msgs, window=10, overlap=2)
        # 步长 8：0..10, 8..18, 16..25
        assert len(chunks) == 3
        assert chunks[0]["msg_ids"][:2] == ["m0", "m1"]
        assert chunks[1]["msg_ids"][0] == "m8"

    def test_expand_chunks(self):
        chunks = [
            {"msg_ids": ["a", "b"], "text": "x"},
            {"msg_ids": ["b", "c"], "text": "y"},
            {"msg_ids": ["d"], "text": "z"},
        ]
        assert expand_chunks_to_messages(chunks, max_messages=20) == ["a", "b", "c", "d"]
        assert expand_chunks_to_messages(chunks, max_messages=2) == ["a", "b"]


class TestCompare:
    def test_rerank_delta_reported(self):
        rrf = [{"case_id": "Q1", "ranked_ids": ["a", "b", "c"],
                "relevant_ids": ["c"], "denied": False}]
        rerank = [{"case_id": "Q1", "ranked_ids": ["c", "a", "b"],
                   "relevant_ids": ["c"], "denied": False}]
        report = compare_schemes({"rrf": rrf, "rrf+rerank": rerank})
        assert report["rrf"]["mrr@10"] == 0.3333
        assert report["rrf+rerank"]["mrr@10"] == 1.0
        assert report["rerank_delta_recall@5"][0]["recall@5_delta"] == 0.0  # 都命中@5
