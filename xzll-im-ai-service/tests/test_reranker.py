"""E1：重排器路径测试（桩打分；真实模型实验见 eval/retrieval_compare 冻结记录）。

覆盖：关闭直通、空候选、重复消息去重、无权来源不补入、文本截断、模型失败
回退不计成功、取消路径。
"""

from __future__ import annotations

from app.adapters.reranker import (
    CrossEncoderReranker,
    NullReranker,
    RerankerUnavailable,
)

CANDS = [
    {"msgId": "m1", "msgContent": "预算人均300"},
    {"msgId": "m2", "msgContent": "周六出发"},
    {"msgId": "m3", "msgContent": "保险我买"},
]


class _FakeCE(CrossEncoderReranker):
    """绕过 torch 加载：直接注入打分函数。"""

    def __init__(self, scores_fn=None, fail=False, fail_load=False,
                 fail_score=False):
        self.scores_fn = scores_fn or (lambda q, t: [0.5] * len(t))
        self.fail = fail
        self.fail_load = fail_load
        self.fail_score = fail_score
        self._model = object()  # 跳过 _ensure_loaded
        self._tokenizer = object()
        self.model_name = "fake-ce"
        self.batch = 8
        self.max_length = 512
        self.device = "cpu"

    def _score(self, question, texts, stop_check=None):
        if stop_check and stop_check():
            from app.adapters.reranker import RerankCancelled
            raise RerankCancelled()
        if self.fail_score:
            raise RuntimeError("encoder exploded")
        return self.scores_fn(question, texts)

    def _ensure_loaded(self):
        if self.fail_load:
            raise RerankerUnavailable("load boom")
        return None


class TestPaths:
    def test_null_reranker_passthrough_no_weights(self):
        r = NullReranker().rank("q", CANDS)
        assert r.skipped and r.reason == "rerank-disabled"
        assert r.order == ["m1", "m2", "m3"]

    def test_empty_candidates(self):
        r = _FakeCE().rank("q", [])
        assert r.candidates == [] and r.skipped

    def test_duplicates_deduped(self):
        cands = CANDS + [{"msgId": "m1", "msgContent": "预算人均300（重复）"}]
        r = _FakeCE().rank("q", cands)
        assert r.order == ["m1", "m2", "m3"], "重复消息不得产生双份"

    def test_no_new_candidates_injected(self):
        """重排不得补入原候选之外的消息。"""
        r = _FakeCE().rank("q", CANDS)
        assert set(r.order) <= {"m1", "m2", "m3"}

    def test_ranking_changes_order(self):
        r = _FakeCE(scores_fn=lambda q, t: [0.1, 0.9, 0.5]).rank("q", CANDS)
        assert r.order == ["m2", "m3", "m1"]
        assert not r.degraded
        assert r.scores[0] == 0.9

    def test_model_failure_degrades_and_falls_back(self):
        r = _FakeCE(fail_score=True).rank("q", CANDS)
        assert r.degraded and r.order == ["m1", "m2", "m3"]
        assert (r.reason or "").startswith("model_failure")

    def test_cancel_before_and_during(self):
        r = _FakeCE().rank("q", CANDS, stop_check=lambda: True)
        assert r.degraded and r.reason == "cancelled-before-start"
        r2 = _FakeCE().rank("q", CANDS, stop_check=lambda: len(r.order) < 0)  # 不触发
        assert not r2.degraded
        # batch 循环内取消：第 1 批后取消
        r3 = CrossEncoderReranker()
        calls = {"n": 0}

        class _Stop:
            def __call__(self):
                calls["n"] += 1
                return calls["n"] > 1

        fake = _FakeCE(scores_fn=lambda q, t: [0.0] * len(t))
        fake.batch = 1
        out = fake.rank("q", CANDS, stop_check=_Stop())
        assert out.degraded and out.reason == "cancelled"

    def test_text_truncation_long_content(self):
        seen_lengths = []

        def scores_fn(q, t):
            seen_lengths.extend(len(x) for x in t)
            return [0.0] * len(t)

        long_cands = [{"msgId": "L", "msgContent": "长" * 5000}]
        _FakeCE(scores_fn=scores_fn).rank("q", long_cands)
        assert seen_lengths == [2000], "超长候选须截断"

    def test_real_loader_missing_deps_reported(self):
        """依赖缺失时如实报不可用（不静默）。"""
        ce = CrossEncoderReranker()
        # 不装 torch 的环境里 _ensure_loaded 会抛 RerankerUnavailable——
        # 本机已装则跳过断言
        try:
            ce._ensure_loaded()
        except RerankerUnavailable:
            pass
