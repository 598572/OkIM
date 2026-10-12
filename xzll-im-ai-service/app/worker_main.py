"""worker 进程入口：独立于 API 进程运行（分进程，开发方案 §4）。

启动：uv run python -m app.worker_main
职责：租约抢占执行 + 回调投递两个线程。
"""

from __future__ import annotations

import threading

from app.adapters.chat import build_chat_model
from app.adapters.embedding import build_embedding_model
from app.adapters.java_client import JavaClient
from app.adapters.qdrant_store import QdrantStore
from app.config import get_settings
from app.flows.indexer import IndexJobWorker
from app.store.job_repository import JobRepository
from app.store.mongo import create_database
from app.worker.lease_worker import CallbackSender, LeaseWorker


def main() -> None:
    settings = get_settings()
    if settings.mongo_uri.startswith("mongomock://"):
        import mongomock

        client = mongomock.MongoClient()
    else:
        from pymongo import MongoClient

        client = MongoClient(settings.mongo_uri, serverSelectionTimeoutMS=5000)
    db = create_database(client, settings.mongo_db)
    repo = JobRepository(db)

    model = build_chat_model(settings)
    embedding = build_embedding_model(settings)
    java = JavaClient(
        base_url=settings.java_base_url,
        internal_key=settings.internal_token,
        service_token=settings.service_token,
        timeout_seconds=settings.task_timeout_seconds,
    )
    store = QdrantStore(url=settings.qdrant_url,
                        collection=settings.qdrant_collection,
                        dimensions=embedding.dimensions())
    worker = LeaseWorker(repo=repo, model=model, java=java, settings=settings,
                         qa_store=store, qa_embedding=embedding, trace_mongo_db=db)
    index_worker = IndexJobWorker(java=java, embedding=embedding, settings=settings,
                                  store=store, worker_id=f"{worker.worker_id}-idx")
    sender = CallbackSender(
        repo=repo, java_base_url=settings.java_base_url,
        internal_key=settings.internal_token, service_token=settings.service_token,
        retry_seconds=settings.callback_retry_seconds,
        max_retries=settings.callback_max_retries,
    )
    threads = [
        threading.Thread(target=worker.run_forever, name="lease-worker", daemon=True),
        # 注意：run_forever(repo) 是阻塞循环，必须传 callable 而非内联调用——
        # 内联会让主线程卡死在构造阶段，lease/callback 线程永不启动（2026-10-01 部署实录）
        threading.Thread(target=index_worker.run_forever, args=(repo,),
                         name="index-worker", daemon=True),
        threading.Thread(target=sender.run_forever, name="callback-sender", daemon=True),
    ]
    for t in threads:
        t.start()
    print(f"[ai-worker] started: worker_id={worker.worker_id}, mongo={settings.mongo_db}, "
          f"model={model.name()}")
    try:
        threads[0].join()
    except KeyboardInterrupt:
        worker.stop()
        sender.stop()


if __name__ == "__main__":
    main()
