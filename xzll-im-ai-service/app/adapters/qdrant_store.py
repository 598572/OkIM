"""Qdrant 封装（B 批）：可重建索引的向量库，权限边界由授权 ID 过滤保证。

- 集合按配置命名；payload 携带 grant_id/chat_id/msg_ids 等，查询只按
  Java 为当前任务指定的授权过滤（开发方案 §7.1：首版允许同一原文在不同授权下重复建索引）。
- 测试/离线：AI_QDRANT_URL=":memory:" 使用 qdrant-client 内存模式，无需真实服务。
- point id 确定性：hash(grantId+chunk key)，重复建索引为覆盖写，天然幂等。
"""

from __future__ import annotations

import uuid

from qdrant_client import QdrantClient
from qdrant_client import models as qmodels


class QdrantStore:
    def __init__(self, *, url: str, collection: str, dimensions: int) -> None:
        self._client = QdrantClient(":memory:") if url == ":memory:" else QdrantClient(url=url)
        self._collection = collection
        self._dimensions = dimensions
        self._ensure_collection()

    def _ensure_collection(self) -> None:
        if not self._client.collection_exists(self._collection):
            self._client.create_collection(
                collection_name=self._collection,
                vectors_config=qmodels.VectorParams(
                    size=self._dimensions, distance=qmodels.Distance.COSINE
                ),
            )
            self._client.create_payload_index(
                collection_name=self._collection,
                field_name="grant_id",
                field_schema=qmodels.PayloadSchemaType.KEYWORD,
            )
            self._client.create_payload_index(
                collection_name=self._collection,
                field_name="msg_id",
                field_schema=qmodels.PayloadSchemaType.KEYWORD,
            )

    @staticmethod
    def point_id(grant_id: str, chunk_key: str) -> str:
        return str(uuid.uuid5(uuid.NAMESPACE_URL, f"{grant_id}:{chunk_key}"))

    def upsert_chunks(self, *, grant_id: str, chunks: list[dict], vectors: list[list[float]]) -> int:
        """chunks: [{key, text, msg_ids, msg_ids_all, times, version}]；返回写入点数。"""
        if not chunks:
            return 0
        points = [
            qmodels.PointStruct(
                id=self.point_id(grant_id, chunk["key"]),
                vector=vector,
                payload={
                    "grant_id": grant_id,
                    "text": chunk["text"],
                    "msg_id": chunk["msg_ids"][0],
                    "msg_ids": chunk["msg_ids_all"],
                    "times": chunk["times"],
                    "version": chunk["version"],
                },
            )
            for chunk, vector in zip(chunks, vectors)
        ]
        self._client.upsert(collection_name=self._collection, points=points, wait=True)
        return len(points)

    def delete_by_msg(self, *, grant_id: str, msg_id: str) -> int:
        """删除授权范围内含该消息的所有片段（撤回墓碑）。返回删除前的点数用于日志。"""
        points, _ = self._client.scroll(
            collection_name=self._collection,
            scroll_filter=qmodels.Filter(must=[
                qmodels.FieldCondition(key="grant_id", match=qmodels.MatchValue(value=grant_id)),
                qmodels.FieldCondition(key="msg_id", match=qmodels.MatchValue(value=msg_id)),
            ]),
            limit=1000,
        )
        if not points:
            return 0
        self._client.delete(
            collection_name=self._collection,
            points_selector=qmodels.PointIdsList(points=[p.id for p in points]),
            wait=True,
        )
        return len(points)

    def search(self, *, vector: list[float], grant_ids: list[str], top_k: int = 10) -> list[dict]:
        """授权过滤检索：只返回授权集合（单会话=单元素；M3 scope=ALL=多 grant 并集）下的片段。"""
        grant_ids = [str(g) for g in grant_ids if str(g)]
        match = (qmodels.MatchValue(value=grant_ids[0]) if len(grant_ids) == 1
                 else qmodels.MatchAny(any=grant_ids))
        hits = self._client.query_points(
            collection_name=self._collection,
            query=vector,
            limit=top_k,
            query_filter=qmodels.Filter(must=[
                qmodels.FieldCondition(key="grant_id", match=match),
            ]),
        ).points
        return [
            {
                "score": hit.score,
                "text": (hit.payload or {}).get("text", ""),
                "msg_ids": (hit.payload or {}).get("msg_ids", []),
                "times": (hit.payload or {}).get("times", []),
                "msg_id": (hit.payload or {}).get("msg_id", ""),
            }
            for hit in hits
        ]
