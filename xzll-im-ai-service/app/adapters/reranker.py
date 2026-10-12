"""E1：候选重排适配器（可开关；关闭时不加载任何模型权重）。

协议：输入问题与**获准**候选（含原文），输出按重排分排序的候选列表——
只保留输入候选的原消息 ID 与原文，**不得补入原候选之外的消息**；分数是
相关性排序依据，不是答案正确概率。

实现：
- ``CrossEncoderReranker``：BAAI/bge-reranker-v2-m3（transformers auto，
  惰性加载——首次 rank 才 import torch/transformers；依赖缺失抛 RerankerUnavailable）；
- ``NullReranker``：开关关闭时的直通实现（原序返回，记录 skipped）；
- ``RerankResult``：候选 + rerank 分 + 原始位置；重复消息按原 ID 去重
  （重复消息不产生双份分数）。

失败语义（计划 §4 E1）：模型失败/取消时**如实回退到重排前顺序**并标记
degraded——回退结果不得计作重排成功。
"""

from __future__ import annotations

from typing import Any

DEFAULT_MODEL = "BAAI/bge-reranker-v2-m3"
DEFAULT_REVISION = "main"          # 冻结 revision（E1 实验记录复述）
DEFAULT_MAX_LENGTH = 512           # 截断参数（冻结）
DEFAULT_BATCH = 8


class RerankerUnavailable(Exception):
    """依赖缺失/模型加载失败——调用方应回退并如实标记。"""


class RerankCancelled(Exception):
    pass


class RerankResult:
    def __init__(self, *, candidates: list[dict[str, Any]], scores: list[float],
                 degraded: bool, model: str | None, skipped: bool = False,
                 reason: str | None = None):
        self.candidates = candidates
        self.scores = scores
        self.degraded = degraded
        self.model = model
        self.skipped = skipped
        self.reason = reason

    @property
    def order(self) -> list[str]:
        return [str(c.get("msgId")) for c in self.candidates]


def _dedupe_by_msgid(candidates: list[dict[str, Any]]):
    seen: set[str] = set()
    out = []
    for c in candidates:
        mid = str(c.get("msgId"))
        if mid in seen:
            continue
        seen.add(mid)
        out.append(c)
    return out


class NullReranker:
    """开关关闭：不加载权重，原序直通。"""

    def rank(self, question: str, candidates: list[dict[str, Any]],
             stop_check=None) -> RerankResult:
        c = _dedupe_by_msgid(candidates)
        return RerankResult(candidates=c, scores=[0.0] * len(c),
                            degraded=False, model=None, skipped=True,
                            reason="rerank-disabled")


class CrossEncoderReranker:
    """交叉编码器重排（bge-reranker-v2-m3）。惰性加载；失败如实回退。"""

    def __init__(self, *, model: str = DEFAULT_MODEL, revision: str = DEFAULT_REVISION,
                 max_length: int = DEFAULT_MAX_LENGTH, batch: int = DEFAULT_BATCH,
                 device: str = "cpu"):
        self.model_name = model
        self.revision = revision
        self.max_length = max_length
        self.batch = batch
        self.device = device
        self._tokenizer = None
        self._model = None

    def _ensure_loaded(self):
        if self._model is not None:
            return
        try:
            import torch  # noqa: F401
            from transformers import AutoModelForSequenceClassification, AutoTokenizer
        except ImportError as exc:
            raise RerankerUnavailable(f"依赖缺失: {exc}") from exc
        try:
            self._tokenizer = AutoTokenizer.from_pretrained(
                self.model_name, revision=self.revision)
            self._model = AutoModelForSequenceClassification.from_pretrained(
                self.model_name, revision=self.revision).to(self.device).eval()
        except Exception as exc:
            raise RerankerUnavailable(f"模型加载失败: {exc}") from exc

    def _score(self, question: str, texts: list[str], stop_check=None) -> list[float]:
        import torch

        scores: list[float] = []
        with torch.no_grad():
            for i in range(0, len(texts), self.batch):
                if stop_check and stop_check():
                    raise RerankCancelled()
                chunk = texts[i:i + self.batch]
                pairs = [[question, t] for t in chunk]
                enc = self._tokenizer(pairs, padding=True, truncation=True,
                                      max_length=self.max_length, return_tensors="pt"
                                      ).to(self.device)
                logits = self._model(**enc).logits.view(-1).float()
                scores.extend(logits.tolist())
        return scores

    def rank(self, question: str, candidates: list[dict[str, Any]],
             stop_check=None) -> RerankResult:
        """重排获准候选。失败/取消 → degraded 回退（原序），不计作重排成功。"""
        unique = _dedupe_by_msgid(candidates)
        if not unique or not question.strip():
            return RerankResult(candidates=unique, scores=[0.0] * len(unique),
                                degraded=False, model=self.model_name,
                                skipped=True, reason="empty-candidates")
        try:
            self._ensure_loaded()
        except RerankerUnavailable as exc:
            return RerankResult(candidates=unique, scores=[0.0] * len(unique),
                                degraded=True, model=self.model_name,
                                reason=f"unavailable:{exc}")

        def _cancelled() -> bool:
            return bool(stop_check and stop_check())

        if _cancelled():
            return RerankResult(candidates=unique, scores=[0.0] * len(unique),
                                degraded=True, model=self.model_name,
                                reason="cancelled-before-start")
        texts = [(c.get("msgContent") or c.get("text") or "")[:2000]
                 for c in unique]  # 文本截断（超长候选按 2000 字截断后进编码器）
        try:
            scores = self._score(question, texts, stop_check=stop_check)
        except RerankCancelled:
            return RerankResult(candidates=unique, scores=[0.0] * len(unique),
                                degraded=True, model=self.model_name,
                                reason="cancelled")
        except Exception as exc:  # 模型失败：回退原序，不计作重排成功
            return RerankResult(candidates=unique, scores=[0.0] * len(unique),
                                degraded=True, model=self.model_name,
                                reason=f"model_failure:{type(exc).__name__}")
        order = sorted(range(len(unique)), key=lambda i: -scores[i])
        ranked = [unique[i] for i in order]
        return RerankResult(candidates=ranked, scores=[scores[i] for i in order],
                            degraded=False, model=self.model_name)
