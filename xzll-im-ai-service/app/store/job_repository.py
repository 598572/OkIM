"""作业仓库：幂等提交、租约抢占、代次守卫、事件追加。

并发语义（开发方案 §5.1）：
- 抢占：find_one_and_update 原子把 PENDING（或租约过期的 RUNNING）转为 RUNNING 并递增 generation；
- 续租：只有持有同一 (owner, generation) 的 worker 能续租；
- 提交：条件更新 generation == 自己的代次，旧 worker 的结果无法覆盖新代次；
- 外部模型可能重复收费，不能宣称模型调用恰好一次。
"""

from __future__ import annotations

import hashlib
import json
import time
from typing import Any

from pymongo import ReturnDocument

from app.models.jobs import JobStatus, now_ms
from app.store.mongo import CALLBACK_OUTBOX, INDEX_JOBS, JOBS

WORKER_ID_SUFFIX = "-worker"


def request_hash(request: dict[str, Any]) -> str:
    """对请求做规范化哈希：同 ID 不同内容冲突判定（键序无关）。"""
    canonical = json.dumps(request, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


class JobConflictError(Exception):
    """同 taskId 但请求内容不同。"""


class JobRepository:
    def __init__(self, db) -> None:  # db: pymongo database（测试注入 mongomock）
        self.db = db
        self.jobs = db[JOBS]
        self.outbox = db[CALLBACK_OUTBOX]
        self.index_jobs = db[INDEX_JOBS]

    # ------------------------------------------------------------ 提交

    def submit(
        self,
        *,
        task_id: str,
        task_type: str,
        mode: str,
        request: dict[str, Any],
    ) -> tuple[dict[str, Any], bool]:
        """幂等提交。返回 (作业文档, 是否新建)。作业落库成功才算受理。"""
        from app.models.jobs import new_job_document

        rh = request_hash(request)
        doc = new_job_document(
            task_id=task_id, task_type=task_type, mode=mode, request=request, request_hash=rh
        )
        try:
            self.jobs.insert_one(dict(doc))
            return dict(doc), True
        except Exception as exc:  # DuplicateKeyError 及兼容驱动的同名错误
            if "E11000" not in str(exc) and type(exc).__name__ != "DuplicateKeyError":
                raise
        existing = self.jobs.find_one({"_id": task_id})
        if existing is None:
            raise
        if existing.get("request_hash") != rh:
            raise JobConflictError(
                f"taskId={task_id} 已存在但请求内容不同（request_hash 不一致）"
            )
        return existing, False

    # ------------------------------------------------------------ 查询

    def get(self, task_id: str) -> dict[str, Any] | None:
        return self.jobs.find_one({"_id": task_id})

    def get_exec_view(self, task_id: str) -> dict[str, Any] | None:
        """执行状态视图：不含完整请求与事件明细。"""
        doc = self.get(task_id)
        if doc is None:
            return None
        return {
            "taskId": doc["task_id"],
            "status": doc["status"],
            "generation": doc["generation"],
            "result": doc.get("result"),
            "usage": doc.get("usage"),
            "model_name": doc.get("model_name"),
            "error": doc.get("error"),
            "created_at_ms": doc["created_at_ms"],
            "finished_at_ms": doc.get("finished_at_ms"),
        }

    # ------------------------------------------------------------ 抢占/续租

    def claim_next(self, *, worker_id: str, lease_seconds: float, max_attempts: int) -> dict[str, Any] | None:
        """原子抢占一个可执行作业：PENDING，或租约过期的 RUNNING（只读流程可重试）。"""
        now = now_ms()
        expire = now - int(lease_seconds * 1000)
        claimable = {
            "$or": [
                {"status": JobStatus.PENDING},
                {"status": JobStatus.RUNNING, "lease.expires_at_ms": {"$lt": now}},
            ]
        }
        update = {
            "$set": {
                "status": JobStatus.RUNNING,
                "lease": {
                    "owner": worker_id,
                    "expires_at_ms": now + int(lease_seconds * 1000),
                    "generation": 0,  # 占位，下方 $inc 真正递增
                },
                "updated_at_ms": now,
            },
            "$inc": {"generation": 1},
        }
        doc = self.jobs.find_one_and_update(
            claimable, update, return_document=ReturnDocument.AFTER
        )
        if doc is None:
            return None
        generation = doc["generation"]
        if doc.get("attempt_count", 0) >= max_attempts and generation > 1:
            # 已达重试上限：标记失败，让调度器看到明确失败而不是无限重试
            self.jobs.update_one(
                {"_id": doc["_id"], "generation": generation},
                {"$set": {
                    "status": JobStatus.FAILED,
                    "error": {"code": "MAX_ATTEMPTS_EXCEEDED", "message": f"重试次数已达上限 {max_attempts}", "retryable": False},
                    "lease": None, "finished_at_ms": now_ms(), "updated_at_ms": now_ms(),
                }},
            )
            return None
        # 修正 attempt 计数与租约里的代次
        self.jobs.update_one(
            {"_id": doc["_id"], "generation": generation},
            {"$set": {"lease.generation": generation},
             "$inc": {"attempt_count": 1}},
        )
        doc["lease"]["generation"] = generation
        doc["attempt_count"] = doc.get("attempt_count", 0) + 1
        return doc

    def renew_lease(self, task_id: str, *, owner: str, generation: int, lease_seconds: float) -> bool:
        res = self.jobs.update_one(
            {"_id": task_id, "lease.owner": owner, "lease.generation": generation,
             "status": JobStatus.RUNNING},
            {"$set": {"lease.expires_at_ms": now_ms() + int(lease_seconds * 1000),
                      "updated_at_ms": now_ms()}},
        )
        return res.matched_count == 1

    def release_lease(self, task_id: str, *, owner: str, generation: int,
                      back_to_pending: bool) -> None:
        """释放租约。back_to_pending=True 时任务回到队列等待重试（只读流程失败）。"""
        next_status = JobStatus.PENDING if back_to_pending else JobStatus.RUNNING
        self.jobs.update_one(
            {"_id": task_id, "lease.owner": owner, "lease.generation": generation},
            {"$set": {"lease": None, "status": next_status, "updated_at_ms": now_ms()}},
        )

    # ------------------------------------------------------------ 执行过程

    def append_event(self, task_id: str, *, owner: str, generation: int, event: dict[str, Any],
                     stream_text: str | None = None) -> bool:
        """追加执行事件；仅当前代次持有者可写。stream_text 用于断流重连快照。

        events 只保留最近 EVENTS_KEEP 条（$slice），防止长流任务文档膨胀；
        早期增量已在 snapshot.streamText 里，不要求逐 Token 精确回放。
        """
        events_keep = -800
        update: dict[str, Any] = {
            "$push": {"events": {"$each": [event], "$slice": events_keep}},
            "$set": {"updated_at_ms": now_ms()},
        }
        if stream_text is not None:
            update["$set"]["stream_text"] = stream_text
        res = self.jobs.update_one(
            {"_id": task_id, "lease.owner": owner, "lease.generation": generation}, update
        )
        return res.matched_count == 1

    def renew(self, task_id: str, *, owner: str, generation: int, lease_seconds: float) -> bool:
        """流程执行中的租约续期（多 worker 部署防双跑）。失败=租约已被他人接管。"""
        return self.renew_lease(task_id, owner=owner, generation=generation,
                                lease_seconds=lease_seconds)

    def check_cancelled(self, task_id: str) -> bool:
        doc = self.jobs.find_one({"_id": task_id}, {"status": 1})
        return bool(doc and doc["status"] == JobStatus.CANCELLED)

    # ------------------------------------------------------------ 终态提交

    def commit_success(self, task_id: str, *, owner: str, generation: int,
                       result: dict[str, Any], usage: dict[str, Any] | None,
                       model_name: str | None) -> dict[str, Any] | None:
        """条件提交成功结果：generation 不一致（已被新 worker 抢占）时返回 None，结果作废。"""
        return self.jobs.find_one_and_update(
            {"_id": task_id, "lease.owner": owner, "lease.generation": generation,
             "status": JobStatus.RUNNING},
            {"$set": {
                "status": JobStatus.SUCCEEDED, "result": result, "usage": usage,
                "model_name": model_name, "lease": None,
                "finished_at_ms": now_ms(), "updated_at_ms": now_ms(),
            }},
            return_document=ReturnDocument.AFTER,
        )

    def commit_failure(self, task_id: str, *, owner: str, generation: int,
                       code: str, message: str, retryable: bool,
                       max_attempts: int) -> dict[str, Any] | None:
        """失败提交：可重试且未达上限则回 PENDING 等待下次抢占；否则落明确失败并发出 error 事件。"""
        doc = self.jobs.find_one(
            {"_id": task_id, "lease.owner": owner, "lease.generation": generation}
        )
        if doc is None:
            return None
        attempts = doc.get("attempt_count", 1)
        if retryable and attempts < max_attempts:
            self.release_lease(task_id, owner=owner, generation=generation, back_to_pending=True)
            self.jobs.update_one(
                {"_id": task_id},
                {"$push": {"events": {"type": "error", "seq": -1, "at_ms": now_ms(),
                                      "data": {"code": code, "message": message, "retryable": True,
                                               "attempt": attempts}}}},
            )
            return self.get(task_id)
        committed = self.jobs.find_one_and_update(
            {"_id": task_id, "lease.owner": owner, "lease.generation": generation},
            {"$set": {
                "status": JobStatus.FAILED,
                "error": {"code": code, "message": message, "retryable": False},
                "lease": None, "finished_at_ms": now_ms(), "updated_at_ms": now_ms(),
            }},
            return_document=ReturnDocument.AFTER,
        )
        if committed is not None:
            # 终态失败必须发出 error 事件（契约 §1）：SSE 订阅方据此向用户展示失败原因
            next_seq = max((e["seq"] for e in (committed.get("events") or [])), default=0) + 1
            self.jobs.update_one(
                {"_id": task_id},
                {"$push": {"events": {"type": "error", "seq": next_seq, "at_ms": now_ms(),
                                      "data": {"taskId": task_id, "generation": generation,
                                               "seq": next_seq, "code": code,
                                               "message": message, "retryable": False}}},
                 "$set": {"updated_at_ms": now_ms()}},
            )
            return self.get(task_id)
        return committed

    def cancel(self, task_id: str) -> dict[str, Any] | None:
        """Java 发起的取消：未完成的作业置 CANCELLED；已完成的返回现状态由调用方判断。"""
        return self.jobs.find_one_and_update(
            {"_id": task_id, "status": {"$in": [JobStatus.PENDING, JobStatus.RUNNING]}},
            {"$set": {"status": JobStatus.CANCELLED, "lease": None,
                      "finished_at_ms": now_ms(), "updated_at_ms": now_ms()}},
            return_document=ReturnDocument.AFTER,
        )

    # ------------------------------------------------------------ 索引作业（B 批）

    def submit_index_job(self, *, index_job_id: str, index_grant_id: str, job_type: str,
                         chat_id: str, chat_type: str, visible_from_ms: int,
                         watermark_time_ms: int, watermark_msg_id: str | None) -> tuple[dict, bool]:
        """幂等登记索引作业：同 indexJobId 复用。返回 (作业, 是否新建)。"""
        from app.models.jobs import now_ms as _now

        doc = {
            "_id": index_job_id,
            "index_grant_id": index_grant_id,
            "job_type": job_type,
            "chat_id": chat_id,
            "chat_type": chat_type,
            "visible_from_ms": visible_from_ms,
            "watermark_time_ms": watermark_time_ms,
            "watermark_msg_id": watermark_msg_id,
            "status": "PENDING",
            "lease": None,
            "indexed_count": 0,
            "error": None,
            "created_at_ms": _now(),
            "updated_at_ms": _now(),
        }
        try:
            self.index_jobs.insert_one(dict(doc))
            return doc, True
        except Exception as exc:
            if "E11000" not in str(exc) and type(exc).__name__ != "DuplicateKeyError":
                raise
        existing = self.index_jobs.find_one({"_id": index_job_id})
        if existing is None:
            raise
        return existing, False

    def claim_index_job(self, *, worker_id: str, lease_seconds: float) -> dict[str, Any] | None:
        now = now_ms()
        return self.index_jobs.find_one_and_update(
            {"$or": [
                {"status": "PENDING"},
                {"status": "RUNNING", "lease.expires_at_ms": {"$lt": now}},
            ]},
            {"$set": {"status": "RUNNING",
                      "lease": {"owner": worker_id,
                                "expires_at_ms": now + int(lease_seconds * 1000)}}},
            return_document=ReturnDocument.AFTER,
        )

    def finish_index_job(self, job_oid: Any, *, status: str, indexed_count: int | None = None,
                         error: str | None = None, retryable: bool = False,
                         max_attempts: int = 3) -> None:
        """终态索引作业；可重试失败（未达上限）回 PENDING 等待下次抢占。"""
        doc = self.index_jobs.find_one({"_id": job_oid})
        if doc is None:
            return
        update: dict[str, Any] = {"status": status, "lease": None,
                                  "updated_at_ms": now_ms()}
        if indexed_count is not None:
            update["indexed_count"] = indexed_count
        if error is not None:
            update["error"] = error
        if status == "FAILED" and retryable and doc.get("fail_count", 0) + 1 < max_attempts:
            update["status"] = "PENDING"
        self.index_jobs.update_one(
            {"_id": job_oid},
            {"$set": update, "$inc": {"fail_count": 1 if status == "FAILED" else 0}})

    # ------------------------------------------------------------ 回调 outbox

    def enqueue_callback(self, task_id: str, *, payload: dict[str, Any]) -> str:
        oid = self.outbox.insert_one({
            "task_id": task_id,
            "payload": payload,
            "status": "PENDING",
            "attempts": 0,
            "next_attempt_at_ms": now_ms(),
            "created_at_ms": now_ms(),
        }).inserted_id
        return str(oid)

    def claim_due_callback(self) -> dict[str, Any] | None:
        return self.outbox.find_one_and_update(
            {"status": "PENDING", "next_attempt_at_ms": {"$lte": now_ms()}},
            {"$inc": {"attempts": 1}, "$set": {"updated_at_ms": now_ms()}},
            return_document=ReturnDocument.AFTER,
        )

    def finish_callback(self, oid: Any, *, ok: bool, status_code: int | None,
                        retry_seconds: float, max_retries: int) -> None:
        if ok:
            self.outbox.update_one({"_id": oid},
                                   {"$set": {"status": "DELIVERED", "delivered_at_ms": now_ms(),
                                             "last_status": status_code}})
            return
        doc = self.outbox.find_one({"_id": oid})
        attempts = (doc or {}).get("attempts", 1)
        if attempts >= max_retries:
            self.outbox.update_one({"_id": oid},
                                   {"$set": {"status": "DEAD", "last_status": status_code,
                                             "failed_at_ms": now_ms()}})
            return
        self.outbox.update_one({"_id": oid},
                               {"$set": {"status": "PENDING",
                                         "next_attempt_at_ms": now_ms() + int(retry_seconds * 1000),
                                         "last_status": status_code}})
