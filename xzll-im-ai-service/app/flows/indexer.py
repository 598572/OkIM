"""索引作业执行器（B 批）：回填/实时/失效三类作业都由 Java 创建并绑定授权。

幂等与失效语义：
- 向量点 ID = hash(grantId+片段)，重复执行为覆盖写；
- 取数由 Java 现场复核撤回与授权（WITHDRAWN 项删除对应向量）→ 乱序旧事件不能复活撤回内容；
- 进度先持久化水位（Java），再清理本地作业。
"""

from __future__ import annotations

import hashlib
import json
from typing import Any

from app.adapters.chat import ChatModelError
from app.adapters.java_client import JavaClient
from app.adapters.qdrant_store import QdrantStore
from app.config import Settings
from app.flows.base import FlowError
from app.flows.indexing import chunk_messages

MAX_PAGES_PER_JOB = 200  # 单次作业最大取数页数（防打点失控；回填靠多次水位推进分批完成）


class IndexJobWorker:
    def __init__(self, *, java: JavaClient, embedding, settings: Settings,
                 store: QdrantStore, worker_id: str = "idx-1") -> None:
        self.java = java
        self.embedding = embedding
        self.settings = settings
        self.worker_id = worker_id
        self.store = store
        import threading

        self._stop = threading.Event()

    def stop(self) -> None:
        self._stop.set()

    def run_forever(self, repo, poll_interval_seconds: float = 1.0) -> None:
        import time

        while not self._stop.is_set():
            worked = False
            try:
                worked = self.run_one(repo)
            except Exception:
                pass  # 单作业异常不退出循环
            if not worked:
                self._stop.wait(poll_interval_seconds)

    # ------------------------------------------------------------ 供 worker 主循环调用

    def run_one(self, repo) -> bool:
        """原子抢占一个索引作业并执行。返回是否执行了作业。"""
        job = repo.claim_index_job(worker_id=self.worker_id,
                                   lease_seconds=self.settings.lease_seconds)
        if job is None:
            return False
        try:
            self._execute(repo, job)
        except FlowError as exc:
            repo.finish_index_job(job["_id"], status="FAILED", error=f"{exc.code}: {exc}")
        except ChatModelError as exc:
            code = "MODEL_RATE_LIMIT" if exc.status_code == 429 else "MODEL_UNAVAILABLE"
            repo.finish_index_job(job["_id"], status="FAILED", error=f"{code}: {exc}",
                                  retryable=exc.retryable, max_attempts=self.settings.max_attempts)
        except Exception as exc:
            repo.finish_index_job(job["_id"], status="FAILED",
                                  error=f"INTERNAL_ERROR: {type(exc).__name__}: {exc}")
        return True

    # ------------------------------------------------------------ 执行

    def _execute(self, repo, job: dict[str, Any]) -> None:
        job_type = job["job_type"]
        grant_id = str(job["index_grant_id"])
        index_job_id = str(job["_id"])
        indexed = 0
        cursor_time: int | None = None
        cursor_msg: str | None = None
        watermark_time = int(job.get("watermark_time_ms") or 0)
        watermark_msg = job.get("watermark_msg_id")

        for _ in range(MAX_PAGES_PER_JOB):
            page = self.java.fetch_index_page(
                index_job_id=index_job_id, cursor_time_ms=cursor_time,
                cursor_msg_id=cursor_msg, limit=100)
            items = page.get("items") or []
            texts: list[dict[str, Any]] = []
            for item in items:
                status = item.get("status")
                if status == "WITHDRAWN":
                    indexed += self.store.delete_by_msg(grant_id=grant_id,
                                                        msg_id=str(item["msgId"]))
                    continue
                texts.append(item)
            if texts:
                indexed += self._index_texts(grant_id, texts, job_type)
            if items:
                last = items[-1]
                candidate_time = int(last.get("msgCreateTime") or 0)
                if candidate_time >= watermark_time:
                    watermark_time = candidate_time
                    watermark_msg = str(last.get("msgId") or watermark_msg or "")
            cursor_time = page.get("cursorTimeMs", cursor_time)
            cursor_msg = page.get("cursorMsgId", cursor_msg)
            if not page.get("hasMore"):
                break

        # 水位先持久化到 Java，再标记本地完成
        self.java.report_index_progress(
            index_job_id=index_job_id, status="SUCCEEDED",
            watermark_time_ms=watermark_time, watermark_msg_id=watermark_msg,
            indexed_count=indexed)
        repo.finish_index_job(job["_id"], status="SUCCEEDED", indexed_count=indexed)

    def _index_texts(self, grant_id: str, texts: list[dict[str, Any]], job_type: str) -> int:
        # 回填只处理文本（Java 已过滤）；实时项也只应有文本
        chunks = chunk_messages(texts)
        if not chunks:
            return 0
        vectors = self.embedding.embed([c["text"] for c in chunks])
        written = self.store.upsert_chunks(
            grant_id=grant_id,
            chunks=[{**c, "key": _chunk_key(grant_id, c)} for c in chunks],
            vectors=vectors)
        return written


def _chunk_key(grant_id: str, chunk: dict[str, Any]) -> str:
    payload = json.dumps({"ids": chunk["msg_ids"], "text": chunk["text"]},
                         ensure_ascii=False, sort_keys=True)
    return hashlib.sha1(payload.encode("utf-8")).hexdigest()
