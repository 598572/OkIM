"""内部 API：Java 提交/查询/取消/订阅事件。

鉴权：所有 /internal/* 请求要求 `x-internal-key`（ch9 内部密钥）；
`x-ai-service-token` 为 AI 服务专用密钥（Java 反向调用校验用），此处仅要求内部密钥。
密钥未配置时 fail-open 仅限本地开发（与 Java InternalAuthFilter 行为一致），生产必配。
"""

from __future__ import annotations

import json
import time
from typing import Any

from fastapi import APIRouter, Header, HTTPException, Request
from fastapi.responses import JSONResponse, StreamingResponse

from app.models.jobs import JobStatus, TaskType
from app.store.job_repository import JobConflictError

router = APIRouter(prefix="/internal/v1")

SSE_KEEPALIVE_SECONDS = 15.0
EVENT_STREAM_MAX_SECONDS = 600.0


def _require_internal_key(x_internal_key: str | None, expected: str) -> None:
    if not expected:
        return  # 未配置（本地开发）：与 Java InternalAuthFilter 的 fail-open 行为一致
    if x_internal_key != expected:
        raise HTTPException(status_code=401, detail="internal key mismatch")


def _job_or_404(repo, task_id: str) -> dict[str, Any]:
    job = repo.get(task_id)
    if job is None:
        raise HTTPException(status_code=404, detail="job not found")
    return job


@router.post("/jobs", status_code=202)
def submit_job(body: dict[str, Any], request: Request,
               x_internal_key: str | None = Header(default=None)):
    settings = request.app.state.settings
    repo = request.app.state.repo
    _require_internal_key(x_internal_key, settings.internal_token)

    task_id = body.get("taskId")
    task_type = body.get("taskType")
    mode = body.get("mode", "PERSONAL")
    payload = body.get("request")
    if not task_id or not task_type or not isinstance(payload, dict):
        raise HTTPException(status_code=400, detail="taskId/taskType/request 必填")
    if task_type not in TaskType.__members__:
        raise HTTPException(status_code=400, detail=f"未知任务类型: {task_type}")
    if mode not in ("PERSONAL", "GROUP_PUBLIC"):
        raise HTTPException(status_code=400, detail=f"未知模式: {mode}")
    if payload.get("rangeStartMs") is None or payload.get("rangeEndMs") is None:
        raise HTTPException(status_code=400, detail="request.rangeStartMs/rangeEndMs 必填")
    if int(payload["rangeStartMs"]) >= int(payload["rangeEndMs"]):
        raise HTTPException(status_code=400, detail="时间范围无效（左闭右开）")

    try:
        job, created = repo.submit(
            task_id=task_id, task_type=task_type, mode=mode, request=payload
        )
    except JobConflictError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    body = {
        "taskId": job["task_id"], "status": job["status"],
        "generation": job["generation"], "created": created,
    }
    # 契约 §2：202=新受理，200=已有作业（幂等复用）
    return JSONResponse(status_code=202 if created else 200, content=body)


@router.get("/jobs/{task_id}")
def job_status(task_id: str, request: Request,
               x_internal_key: str | None = Header(default=None)):
    settings = request.app.state.settings
    repo = request.app.state.repo
    _require_internal_key(x_internal_key, settings.internal_token)
    view = repo.get_exec_view(task_id)
    if view is None:
        raise HTTPException(status_code=404, detail="job not found")
    return view


@router.post("/jobs/{task_id}/cancel")
def cancel_job(task_id: str, request: Request,
               x_internal_key: str | None = Header(default=None)):
    settings = request.app.state.settings
    repo = request.app.state.repo
    _require_internal_key(x_internal_key, settings.internal_token)
    _job_or_404(repo, task_id)
    cancelled = repo.cancel(task_id)
    if cancelled is None:
        job = repo.get(task_id)
        return {"taskId": task_id, "status": job["status"], "cancelled": False}
    return {"taskId": task_id, "status": cancelled["status"], "cancelled": True}


def _sse_frame(event_type: str, data: dict[str, Any]) -> str:
    return f"event: {event_type}\ndata: {json.dumps(data, ensure_ascii=False)}\n\n"


@router.post("/index/jobs")
def submit_index_job(body: dict[str, Any], request: Request,
                     x_internal_key: str | None = Header(default=None)):
    """B 批：登记索引作业（幂等，同 indexJobId 复用）。取数由 worker 主动拉取。"""
    settings = request.app.state.settings
    repo = request.app.state.repo
    _require_internal_key(x_internal_key, settings.internal_token)
    index_job_id = body.get("indexJobId")
    index_grant_id = body.get("indexGrantId")
    job_type = body.get("jobType")
    chat_id = body.get("chatId")
    if not index_job_id or not index_grant_id or not job_type or not chat_id:
        raise HTTPException(status_code=400, detail="indexJobId/indexGrantId/jobType/chatId 必填")
    if job_type not in ("BACKFILL", "REALTIME", "INVALIDATE"):
        raise HTTPException(status_code=400, detail=f"未知索引作业类型: {job_type}")
    job, created = repo.submit_index_job(
        index_job_id=str(index_job_id), index_grant_id=str(index_grant_id),
        job_type=job_type, chat_id=str(chat_id),
        chat_type=str(body.get("chatType") or "C2C"),
        visible_from_ms=int(body.get("visibleFromMs") or 0),
        watermark_time_ms=int(body.get("watermarkTimeMs") or 0),
        watermark_msg_id=body.get("watermarkMsgId"),
    )
    return JSONResponse(status_code=202 if created else 200, content={
        "indexJobId": job["_id"], "status": job["status"], "created": created,
    })


@router.get("/jobs/{task_id}/events")
def job_events(task_id: str, request: Request,
               x_internal_key: str | None = Header(default=None)):
    """执行事件流。重连先发 snapshot（已保存状态+已累积文本），再续发后续事件。"""
    settings = request.app.state.settings
    repo = request.app.state.repo
    _require_internal_key(x_internal_key, settings.internal_token)
    job = _job_or_404(repo, task_id)

    def stream():
        # 快照时刻的事件水位：只续发其后事件，历史增量已在 snapshot.streamText 里
        last_seq = max((e["seq"] for e in (job.get("events") or [])), default=0)
        # 1) 快照：让订阅方恢复到已保存状态，不要求逐 Token 精确回放
        snap = {
            "taskId": task_id, "generation": job["generation"], "seq": last_seq,
            "status": job["status"], "streamText": job.get("stream_text") or "",
            "result": job.get("result"), "error": job.get("error"),
        }
        yield _sse_frame("snapshot", snap)
        if job["status"] in (JobStatus.SUCCEEDED, JobStatus.FAILED, JobStatus.CANCELLED):
            yield _sse_frame("status", {"taskId": task_id, "status": job["status"],
                                        "generation": job["generation"], "seq": 0})
            return
        started = time.monotonic()
        idle = 0.0
        # 2) 续发后续事件
        while time.monotonic() - started < EVENT_STREAM_MAX_SECONDS:
            current = repo.get(task_id)
            if current is None:
                return
            fresh = [e for e in (current.get("events") or []) if e["seq"] > last_seq]
            for e in fresh:
                last_seq = max(last_seq, e["seq"])
                yield _sse_frame(e["type"], e["data"])
            if current["status"] in (JobStatus.SUCCEEDED, JobStatus.FAILED, JobStatus.CANCELLED):
                if current["status"] == JobStatus.FAILED and current.get("error"):
                    # 终态失败：按契约补发 error 帧，让用户看到真实失败原因
                    yield _sse_frame("error", {"taskId": task_id,
                                               "generation": current["generation"],
                                               "seq": last_seq, **current["error"]})
                yield _sse_frame("status", {"taskId": task_id, "status": current["status"],
                                            "generation": current["generation"], "seq": last_seq})
                return
            if not fresh:
                idle += 0.2
                if idle >= SSE_KEEPALIVE_SECONDS:
                    idle = 0.0
                    yield ": keepalive\n\n"
            time.sleep(0.2)

    return StreamingResponse(
        stream(),
        media_type="text/event-stream",
        headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no",
                 "Connection": "keep-alive"},
    )
