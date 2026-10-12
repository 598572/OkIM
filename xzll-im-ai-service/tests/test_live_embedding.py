"""真实 Embedding 供应商 live 单测（2026-10-05 接入智谱 embedding-3）。

运行方式（key 只经环境注入）：
  AI_EMBEDDING_PROVIDER=openai_compat \
  AI_EMBEDDING_BASE_URL=https://open.bigmodel.cn/api/paas/v4 \
  AI_EMBEDDING_API_KEY=<key> \
  AI_EMBEDDING_MODEL=embedding-3 \
  uv run pytest -q tests/test_live_embedding.py

无 AI_EMBEDDING_API_KEY 时整文件 skip——CI/离线环境零影响。
验证协议实装（dimensions 下发、向量维度、语义排序），不判定检索质量。
"""

from __future__ import annotations

import os

import pytest

pytestmark = [
    pytest.mark.live,
    pytest.mark.skipif(
        not os.environ.get("AI_EMBEDDING_API_KEY") or not os.environ.get("AI_EMBEDDING_BASE_URL"),
        reason="需要 AI_EMBEDDING_API_KEY/AI_EMBEDDING_BASE_URL，离线环境跳过",
    ),
]


def _model():
    from app.adapters.embedding import OpenAICompatEmbeddingModel

    return OpenAICompatEmbeddingModel(
        base_url=os.environ["AI_EMBEDDING_BASE_URL"],
        api_key=os.environ["AI_EMBEDDING_API_KEY"],
        model=os.environ.get("AI_EMBEDDING_MODEL", "embedding-3"),
        dimensions=int(os.environ.get("AI_EMBEDDING_DIMENSIONS", "1024")),
        timeout_seconds=30,
    )


class TestLiveEmbedding:
    def test_dimensions_match_config(self):
        m = _model()
        vecs = m.embed(["一句话"])
        assert len(vecs) == 1 and len(vecs[0]) == m.dimensions()

    def test_semantic_similarity_orders_pairs(self):
        """同义表述的相似度应显著高于无关对——向量通道的立身之本。"""
        m = _model()
        texts = ["为什么改期", "最终确定改到9月27日周日", "今天中午食堂吃了火锅"]
        vecs = m.embed(texts)

        def cos(a, b):
            dot = sum(x * y for x, y in zip(a, b))
            na = sum(x * x for x in a) ** 0.5
            nb = sum(y * y for y in b) ** 0.5
            return dot / (na * nb)

        related = cos(vecs[0], vecs[1])
        unrelated = cos(vecs[0], vecs[2])
        assert related > unrelated, f"同义对({related:.3f})应高于无关对({unrelated:.3f})"
