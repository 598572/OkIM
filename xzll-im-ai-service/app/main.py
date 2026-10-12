"""FastAPI 应用（API 进程）。后台执行器见 worker_main.py，分进程启动（开发方案 §4）。"""

from __future__ import annotations

from fastapi import FastAPI

from app.adapters.chat import build_chat_model
from app.adapters.java_client import JavaClient
from app.api.internal import router as internal_router
from app.api.admin_query import AdminQueryApi
from app.config import get_settings
from app.store.job_repository import JobRepository
from app.store.mongo import create_database
from app.worker.lease_worker import CallbackSender


def create_app() -> FastAPI:
    settings = get_settings()
    app = FastAPI(title="XZLL-IM AI Service", version="0.1.0")
    app.state.settings = settings

    client, db = None, None
    if not settings.mongo_uri.startswith("mongomock://"):
        from pymongo import MongoClient

        client = MongoClient(settings.mongo_uri, serverSelectionTimeoutMS=5000)
        db = create_database(client, settings.mongo_db)
    else:  # 测试/离线演示用 mongomock 内存库
        import mongomock

        client = mongomock.MongoClient()
        db = create_database(client, settings.mongo_db)
    app.state.mongo_client = client
    app.state.repo = JobRepository(db)

    app.include_router(internal_router)
    app.include_router(AdminQueryApi(db, settings.admin_query_key).router)

    @app.get("/health")
    def health():
        return {"status": "UP", "service": settings.service_name}

    return app
