"""作业与事件的领域模型。

状态归属（开发方案 §5.1）：
- Java 任务是用户可见状态的权威；Python 作业只记录执行侧事实
  （尝试、租约、代次、用量、结果、事件）。
- 二者通过同一个 taskId 关联，不共享数据库表。
- 作业写入 Mongo 成功后才返回 202；重复提交复用已有作业，同 ID 不同请求报冲突。
"""

from __future__ import annotations

import time
from enum import StrEnum
from typing import Any


class JobStatus(StrEnum):
    PENDING = "PENDING"      # 已持久化，等待 worker 抢占
    RUNNING = "RUNNING"      # 已被某个 worker 以某一代次抢占
    SUCCEEDED = "SUCCEEDED"  # 执行完成（结果已持久化）
    FAILED = "FAILED"        # 明确失败（达到重试上限或不可重试错误）
    CANCELLED = "CANCELLED"  # Java 侧取消


class TaskType(StrEnum):
    SUMMARY = "SUMMARY"          # 指定范围总结（A 批）
    QUESTION = "QUESTION"        # 带引用问答（B 批）
    EXTRACT_TODOS = "EXTRACT_TODOS"  # 待办候选（C 批）


class EventType(StrEnum):
    STATUS = "status"            # 状态迁移事件
    TEXT_DELTA = "text_delta"    # 流式文本增量（生成中内容）
    RESULT = "result"            # 最终结果快照
    ERROR = "error"              # 错误事件


def now_ms() -> int:
    return int(time.time() * 1000)


class JobDocument(dict):
    """作业文档的轻量封装：字段以 dict 存取，约定见 new_job_document()。

    用 dict 而非 dataclass 的原因：pymongo 往返天然是 dict，包装类只负责
    字段名约定与构造校验，避免双份维护序列化逻辑。
    """

    REQUIRED_TOP_LEVEL = (
        "_id", "task_id", "request_hash", "task_type", "mode",
        "status", "generation", "created_at_ms", "updated_at_ms",
    )


def new_job_document(
    *,
    task_id: str,
    task_type: str,
    mode: str,
    request: dict[str, Any],
    request_hash: str,
    grant_id: str | None = None,
) -> dict[str, Any]:
    """构造初始作业文档。执行代次 generation 从 0 开始，每次抢占 +1。"""
    ts = now_ms()
    return {
        "_id": task_id,                 # taskId 即文档主键：同 ID 幂等由主键保证
        "task_id": task_id,
        "task_type": task_type,         # TaskType 值
        "mode": mode,                   # PERSONAL | GROUP_PUBLIC
        "request": request,             # Java 提交的完整授权请求（会话、范围、问题等）
        "request_hash": request_hash,   # 同 ID 不同内容冲突判定的哈希
        "grant_id": grant_id,           # Java 签发的授权范围 ID（B 批索引场景必填）
        "status": JobStatus.PENDING,
        "generation": 0,                # 当前已抢占到的执行代次
        "lease": None,                  # {owner, expires_at_ms, generation}
        "result": None,                 # 最终结果（结构随任务类型）
        "usage": None,                  # 模型用量（供应商未返回则字段为 null）
        "model_name": None,
        "error": None,                  # {code, message, retryable}
        "events": [],                   # 执行事件（status/text_delta/result/error）
        "callbacks": [],                # 回调投递记录 [{url, ok, status, at_ms, attempts}]
        "created_at_ms": ts,
        "updated_at_ms": ts,
        "finished_at_ms": None,
    }


def append_event(job: dict[str, Any], *, type: EventType, seq: int, data: dict[str, Any]) -> dict[str, Any]:
    """构造一条事件（taskId/generation 由读取方从作业补全，不冗余存储）。"""
    return {"type": type, "seq": seq, "at_ms": now_ms(), "data": data}
