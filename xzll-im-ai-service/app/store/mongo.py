"""Mongo 访问层：独立 AI 库，不读 IM 消息集合（开发方案 §4）。

集合：
- ai_jobs                作业主文档（_id = taskId）
- ai_callback_outbox     回调待投递记录（先持久化结果，再通知 Java）
- ai_index_jobs          索引作业（_id = indexJobId，B 批）
"""

from __future__ import annotations

from pymongo import ASCENDING, MongoClient
from pymongo.database import Database

JOBS = "ai_jobs"
CALLBACK_OUTBOX = "ai_callback_outbox"
INDEX_JOBS = "ai_index_jobs"


def create_database(client: MongoClient, db_name: str) -> Database:
    db = client[db_name]
    db[JOBS].create_index([("status", ASCENDING), ("updated_at_ms", ASCENDING)])
    db[CALLBACK_OUTBOX].create_index([("status", ASCENDING), ("next_attempt_at_ms", ASCENDING)])
    db[INDEX_JOBS].create_index([("status", ASCENDING), ("created_at_ms", ASCENDING)])
    return db
