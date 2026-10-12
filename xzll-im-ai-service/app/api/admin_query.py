"""E5：管理端助手查询（内部只读接口，供 Java console 代理调用）。

与既有 /internal/v1 的差异——**管理查询专用密钥（AI_ADMIN_QUERY_KEY）强制生效：
未配置或请求不带 key 一律 401**（计划 §4 E5.5：「缺少内部 key 或配置为空时拒绝
访问，不能照搬现有未配置即放行的分支」）。

数据源（全部脱敏，不含消息正文/完整提示词）：
- 任务/用量：既有 jobs 集合（JobRepository 同库）；
- 执行轨迹：ai_trace_spans（E3 MongoTraceSink 写入；无记录如实报 missing）；
- 评测批次：ai_eval_batches / ai_eval_items（eval/import_eval.py 受控导入）。
"""

from __future__ import annotations

import time
from typing import Any

from fastapi import APIRouter, Header, HTTPException, Query

from app.store.mongo import JOBS

SPAN_COLLECTION = "ai_trace_spans"
EVAL_BATCH_COLLECTION = "ai_eval_batches"
EVAL_ITEM_COLLECTION = "ai_eval_items"
SCHEMA_VERSION = 1

# 任务摘要的字段投影：管理端可见的最小集合（不含 request/result 正文）
_TASK_PROJECTION = {
    "_id": 0, "task_id": 1, "task_type": 1, "mode": 1, "status": 1,
    "generation": 1, "attempts": 1, "model_name": 1, "usage": 1,
    "error_code": 1, "error_msg": 1, "created_at_ms": 1, "updated_at_ms": 1,
}


def _require_admin_key(x_admin_key: str | None, expected: str | None) -> None:
    if not expected:
        # 计划明确：管理查询专用 key 未配置时拒绝（不沿用 fail-open）
        raise HTTPException(status_code=401, detail="admin query key not configured")
    if x_admin_key != expected:
        raise HTTPException(status_code=401, detail="admin key mismatch")


def _now_ms() -> int:
    return time.time_ns() // 1_000_000


def _percentile(values: list[float], p: float) -> float | None:
    if not values:
        return None
    values = sorted(values)
    idx = min(len(values) - 1, int(round(p / 100 * (len(values) - 1))))
    return round(values[idx], 1)


def _terminal_ms(job: dict[str, Any]) -> float | None:
    created = job.get("created_at_ms")
    updated = job.get("updated_at_ms")
    if not created or not updated:
        return None
    try:
        return max(0.0, (int(updated) - int(created)) / 1000.0)
    except (TypeError, ValueError):
        return None


class AdminQueryApi:
    """挂载到 FastAPI 的助手管理查询路由（依赖 Mongo db 注入）。"""

    def __init__(self, db, admin_key: str | None):
        self.db = db
        self.admin_key = admin_key
        self.jobs = db[JOBS]
        self.spans = db[SPAN_COLLECTION]
        self.batches = db[EVAL_BATCH_COLLECTION]
        self.items = db[EVAL_ITEM_COLLECTION]
        # 实例级 router：多个 app 实例（测试）不得共享 handler 绑定
        self.router = APIRouter(prefix="/internal/v1/assistant")
        self.router.add_api_route("/overview", self.overview, methods=["GET"])
        self.router.add_api_route("/tasks", self.tasks, methods=["GET"])
        self.router.add_api_route("/tasks/{task_id}", self.task_detail, methods=["GET"])
        self.router.add_api_route("/tasks/{task_id}/trace", self.task_trace,
                                  methods=["GET"])
        self.router.add_api_route("/evaluations", self.evaluations, methods=["GET"])
        self.router.add_api_route("/evaluations/{run_id}", self.evaluation_detail,
                                  methods=["GET"])

    async def _guard(self, x_admin_key: str | None) -> None:
        _require_admin_key(x_admin_key, self.admin_key)

    async def overview(self, hours: int = Query(24, ge=1, le=24 * 30),
                       x_admin_key: str | None = Header(None)) -> dict[str, Any]:
        await self._guard(x_admin_key)
        since = _now_ms() - hours * 3600 * 1000
        pipeline = [
            {"$match": {"created_at_ms": {"$gte": since}}},
            {"$group": {"_id": "$status", "count": {"$sum": 1}}},
        ]
        by_status = {doc["_id"]: doc["count"] for doc in self.jobs.aggregate(pipeline)}
        durations = []
        for job in self.jobs.find(
                {"created_at_ms": {"$gte": since},
                 "status": {"$in": ["SUCCEEDED", "FAILED"]}},
                {"created_at_ms": 1, "updated_at_ms": 1}):
            d = _terminal_ms(job)
            if d is not None:
                durations.append(d)
        success, failed = by_status.get("SUCCEEDED", 0), by_status.get("FAILED", 0)
        usage_complete = self.jobs.count_documents(
            {"created_at_ms": {"$gte": since}, "usage.completeness": "complete"})
        # P1-5d（复核）：partial/unknown 分开统计——不能只报 complete
        usage_partial = self.jobs.count_documents(
            {"created_at_ms": {"$gte": since}, "usage.completeness": "partial"})
        usage_unknown = self.jobs.count_documents(
            {"created_at_ms": {"$gte": since},
             "$or": [{"usage.completeness": "unknown"},
                     {"usage.completeness": {"$exists": False}}]})
        return {
            "window_hours": hours,
            "generated_at_ms": _now_ms(),
            "by_status": by_status,
            "success_rate": round(success / (success + failed), 4)
            if (success + failed) else None,
            # P1-5d（复核）：该耗时为 Python 作业 created→updated 差，
            # 不是 App 到业务终态的端到端耗时——口径在字段名中如实声明
            "python_job_duration_seconds": {
                "p50": _percentile(durations, 50),
                "p95": _percentile(durations, 95),
                "sample": len(durations)},
            "usage": {"complete": usage_complete, "partial": usage_partial,
                      "unknown": usage_unknown},
            "source": "python-jobs",
            "source_note": "任务来源=已投递到 Python 的作业；Java 侧未投递即失败"
                           "（如派发达上限）的任务不在此集合中",
        }

    async def tasks(self, status: str | None = None,
                    task_id: str | None = None,
                    hours: int = Query(24 * 30, ge=1, le=24 * 30),
                    limit: int = Query(20, ge=1, le=100),
                    x_admin_key: str | None = Header(None)) -> dict[str, Any]:
        await self._guard(x_admin_key)
        # P1-5c（复核）：补精确 task_id 与时间窗筛选（此前仅状态+limit）
        query: dict[str, Any] = {}
        if task_id:
            query["task_id"] = task_id
        if status:
            query["status"] = status
        query["created_at_ms"] = {"$gte": _now_ms() - hours * 3600 * 1000}
        cursor = (self.jobs.find(query, _TASK_PROJECTION)
                  .sort("created_at_ms", -1).limit(limit))
        return {"tasks": list(cursor), "limit": limit, "hours": hours,
                "source": "python-jobs",
                "source_note": "Java 侧未投递即失败的任务不在此集合中",
                "generated_at_ms": _now_ms()}

    async def task_detail(self, task_id: str,
                          x_admin_key: str | None = Header(None)) -> dict[str, Any]:
        await self._guard(x_admin_key)
        job = self.jobs.find_one({"task_id": task_id}, _TASK_PROJECTION)
        if job is None:
            # 防枚举：不存在与无权访问同一响应
            raise HTTPException(status_code=404, detail="task not found")
        return job

    async def task_trace(self, task_id: str,
                         x_admin_key: str | None = Header(None)) -> dict[str, Any]:
        await self._guard(x_admin_key)
        if self.jobs.find_one({"task_id": task_id}, {"_id": 1}) is None:
            raise HTTPException(status_code=404, detail="task not found")
        limit = int(self.__class__.__name__ and 500)  # 单任务 span 上限保护
        docs = list(self.spans.find(
            {"task_id": task_id},
            {"_id": 0, "trace_id": 1, "span_id": 1, "parent_span_id": 1,
             "name": 1, "status": 1, "duration_ms": 1, "attrs": 1, "kind": 1,
             "run_id": 1, "attempt": 1, "started_at": 1})
            # P1-5c（复核）：按开始时间排序（span_id 为随机值，排序无意义）
            .sort([("started_at", 1), ("span_id", 1)]).limit(limit))
        if not docs:
            # 轨迹缺失如实暴露：不是空轨迹、不是成功空数据
            return {"task_id": task_id, "trace_status": "missing",
                    "spans": [], "note": "该任务无已入库轨迹（早于追踪上线或写出失败）"}
        # P1-5c（复核）：完整性收紧——有任一 span 即 ok 过松；
        # 以关键终态节点（finalize/merge）判定完整性，否则 partial
        names = {d.get("name") for d in docs}
        complete = "finalize" in names
        return {"task_id": task_id,
                "trace_status": "ok" if complete else "partial",
                "trace_note": None if complete else
                "轨迹不完整：缺少 finalize 节点（任务未跑到终态或 span 写出中断）",
                "spans": docs, "generated_at_ms": _now_ms()}

    async def evaluations(self, limit: int = Query(20, ge=1, le=100),
                          x_admin_key: str | None = Header(None)) -> dict[str, Any]:
        await self._guard(x_admin_key)
        cursor = (self.batches.find({}, {"_id": 0})
                  .sort("imported_at_ms", -1).limit(limit))
        return {"batches": list(cursor), "generated_at_ms": _now_ms()}

    async def evaluation_detail(self, run_id: str, verdict: str | None = Query(None),
                                x_admin_key: str | None = Header(None)
                                ) -> dict[str, Any]:
        await self._guard(x_admin_key)
        batch = self.batches.find_one({"run_id": run_id}, {"_id": 0})
        if batch is None:
            raise HTTPException(status_code=404, detail="evaluation not found")
        query: dict[str, Any] = {"run_id": run_id}
        if verdict:
            query["verdict"] = verdict
        items = list(self.items.find(query, {"_id": 0}).sort("case_id", 1))
        return {"batch": batch, "items": items}
