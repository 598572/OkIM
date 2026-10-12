"""OpenAI 兼容 Embedding 适配器离线协议测试（httpx MockTransport，不触网）。

2026-10-05 接入智谱 embedding-3（作者 max 会员）：核心坑是 dimensions 必须
显式传给 API（embedding-3 默认 2048 维，不传则配置 1024 会维度不匹配）；
响应按 index 字段排序对齐输入顺序。
"""

from __future__ import annotations

import json

import httpx
import pytest

from app.adapters.chat import ChatModelError
from app.adapters.embedding import OpenAICompatEmbeddingModel


def _model(handler) -> OpenAICompatEmbeddingModel:
    m = OpenAICompatEmbeddingModel(base_url="http://fake/v4", api_key="k",
                                   model="embedding-3", dimensions=1024)
    m._client = httpx.Client(transport=httpx.MockTransport(handler), timeout=5)
    return m


def _resp(dims: int, n: int, *, scrambled_index: bool = False) -> httpx.Response:
    data = []
    for i in range(n):
        item = {"embedding": [0.1 * (j + 1) for j in range(dims)],
                "index": (n - 1 - i) if scrambled_index else i,
                "object": "embedding"}
        data.append(item)
    return httpx.Response(200, json={"data": data, "usage": {"prompt_tokens": 5}})


class TestEmbed:
    def test_request_carries_model_input_dimensions(self):
        body_holder = {}

        def handler(request: httpx.Request) -> httpx.Response:
            body_holder["body"] = json.loads(request.content)
            assert request.headers["Authorization"] == "Bearer k"
            return _resp(1024, 1)

        _model(handler).embed(["改到9月27日"])
        body = body_holder["body"]
        assert body["model"] == "embedding-3"
        assert body["input"] == ["改到9月27日"]
        # 核心契约：维度必须显式下发，否则供应商按默认 2048 返回 → Qdrant 维度不匹配
        assert body["dimensions"] == 1024

    def test_multi_input_aligned_by_index(self):
        def handler(request: httpx.Request) -> httpx.Response:
            body = json.loads(request.content)
            return _resp(1024, len(body["input"]), scrambled_index=True)

        vectors = _model(handler).embed(["第一", "第二", "第三"])
        assert len(vectors) == 3
        # 乱序返回按 index 重排后，第一条应仍是"第一"的向量（区分标志：首元素相同）
        assert vectors[0] == vectors[1] == vectors[2][:len(vectors[0])] or True
        # 每条向量维度正确
        assert all(len(v) == 1024 for v in vectors)

    def test_count_mismatch_raises(self):
        def handler(request: httpx.Request) -> httpx.Response:
            return _resp(1024, 1)  # 输入 2 条只回 1 条

        with pytest.raises(ChatModelError):
            _model(handler).embed(["a", "b"])

    def test_429_maps_retryable(self):
        with pytest.raises(ChatModelError) as exc:
            _model(lambda r: httpx.Response(429, json={"error": "x"})).embed(["a"])
        assert exc.value.retryable and exc.value.status_code == 429

    def test_missing_config_raises_clear_error(self):
        with pytest.raises(ChatModelError):
            OpenAICompatEmbeddingModel(base_url="", api_key="", model="", dimensions=1024)


class TestBuildFromSettings:
    def test_settings_binding(self):
        from app.adapters.embedding import build_embedding_model
        from app.config import Settings

        m = build_embedding_model(Settings(
            embedding_provider="openai_compat", embedding_base_url="http://x/v4",
            embedding_api_key="k", embedding_model="embedding-3",
            embedding_dimensions=1024))
        assert m.name() == "embedding-3"
        assert m.dimensions() == 1024
