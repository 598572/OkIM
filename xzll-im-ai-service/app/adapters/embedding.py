"""Embedding 适配层（B 批）：与 Chat 完全独立的配置与实现。

- FakeEmbeddingModel：确定性哈希向量（归一化），离线测试检索链路；
  不代表真实语义检索质量。
- OpenAICompatEmbeddingModel：OpenAI 兼容 /embeddings 协议。
"""

from __future__ import annotations

import hashlib
import math
import time
from typing import Protocol

import httpx

from app.adapters.chat import ChatModelError


class EmbeddingModel(Protocol):
    def name(self) -> str: ...

    def dimensions(self) -> int: ...

    def embed(self, texts: list[str]) -> list[list[float]]: ...


def _deterministic_vector(text: str, dims: int) -> list[float]:
    """确定性伪向量：sha256 派生，归一化。稳定可复现，用于离线协议测试。"""
    digest = hashlib.sha256(text.encode("utf-8")).digest()
    vec: list[float] = []
    seed = digest
    while len(vec) < dims:
        for byte in seed:
            vec.append((byte / 255.0) * 2 - 1)
            if len(vec) == dims:
                break
        seed = hashlib.sha256(seed).digest()
    norm = math.sqrt(sum(v * v for v in vec)) or 1.0
    return [v / norm for v in vec]


class FakeEmbeddingModel:
    def __init__(self, dims: int = 64) -> None:
        self._dims = dims

    def name(self) -> str:
        return "fake-embedding"

    def dimensions(self) -> int:
        return self._dims

    def embed(self, texts: list[str]) -> list[list[float]]:
        return [_deterministic_vector(t, self._dims) for t in texts]


class OpenAICompatEmbeddingModel:
    def __init__(self, *, base_url: str, api_key: str, model: str,
                 dimensions: int, timeout_seconds: float = 30.0) -> None:
        if not base_url or not api_key or not model:
            raise ChatModelError(
                "OpenAI 兼容 Embedding 配置不完整"
                "（AI_EMBEDDING_BASE_URL / AI_EMBEDDING_API_KEY / AI_EMBEDDING_MODEL）"
            )
        self._client = httpx.Client(timeout=timeout_seconds)
        self._base_url = base_url.rstrip("/")
        self._api_key = api_key
        self._model = model
        self._dims = dimensions
        self.last_latency_ms: int | None = None

    def name(self) -> str:
        return self._model

    def dimensions(self) -> int:
        return self._dims

    def embed(self, texts: list[str]) -> list[list[float]]:
        start = time.monotonic()
        try:
            resp = self._client.post(
                f"{self._base_url}/embeddings",
                headers={"Authorization": f"Bearer {self._api_key}"},
                # dimensions 必须显式下发：智谱 embedding-3 默认 2048 维，
                # 不传则返回维度与配置/Qdrant collection 不匹配（2026-10-05 接入实录）
                json={"model": self._model, "input": texts,
                      "dimensions": self._dims},
            )
        except httpx.TimeoutException as exc:
            raise ChatModelError(f"Embedding 调用超时: {exc}", retryable=True) from exc
        except httpx.HTTPError as exc:
            raise ChatModelError(f"Embedding 网络错误: {exc}", retryable=True) from exc
        self.last_latency_ms = int((time.monotonic() - start) * 1000)
        if resp.status_code == 429:
            raise ChatModelError("Embedding 限流(429)", status_code=429, retryable=True)
        if resp.status_code >= 400:
            raise ChatModelError(
                f"Embedding 错误 {resp.status_code}: {resp.text[:200]}",
                status_code=resp.status_code,
                retryable=resp.status_code >= 500,
            )
        body = resp.json()
        data = body.get("data") or []
        # 按 index 对齐输入顺序（供应商可能乱序返回）
        ordered = sorted(data, key=lambda item: item.get("index", 0))
        vectors = [item.get("embedding") for item in ordered]
        if len(vectors) != len(texts) or any(v is None for v in vectors):
            raise ChatModelError("Embedding 返回数量与输入不一致", retryable=False)
        return vectors


def build_embedding_model(settings) -> EmbeddingModel:
    if settings.embedding_provider == "fake":
        return FakeEmbeddingModel(dims=settings.embedding_dimensions)
    if settings.embedding_provider == "openai_compat":
        return OpenAICompatEmbeddingModel(
            base_url=settings.embedding_base_url,
            api_key=settings.embedding_api_key,
            model=settings.embedding_model,
            dimensions=settings.embedding_dimensions,
        )
    raise ChatModelError(f"未知的 Embedding 供应商: {settings.embedding_provider}")
