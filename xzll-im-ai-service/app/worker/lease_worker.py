"""后台执行器：租约抢占 → LangGraph 流程 → 条件提交 → 回调 outbox。

设计要点（开发方案 §5.1/§7.3）：
- 只读流程失败可重试：释放租约回 PENDING；达上限落明确失败；
- 旧执行代次不能覆盖新代次结果（commit 是条件更新）；
- 有限并发（worker 线程数配置化），独立超时，不阻塞普通聊天链路；
- 先持久化结果与待回调记录，再通知 Java；回调失败重试，达到上限进入 DEAD 可查状态。
"""

from __future__ import annotations

import threading

from app.observability.trace import JsonlSink, Tracer
import time
import uuid
from typing import Any

from app.adapters.chat import ChatModel, ChatModelError, UsageTrackingChatModel
from app.flows.base import ExecutionGate
from app.adapters.java_client import JavaClient
from app.config import Settings
from app.flows.base import Deadline, EventEmitter, FlowError
from app.flows.qa import QaContext, run_qa_flow
from app.flows.summary import FlowContext, run_summary_flow
from app.models.jobs import JobStatus, TaskType
from app.store.job_repository import JobRepository


class LeaseWorker:
    def __init__(self, *, repo: JobRepository, model: ChatModel, java: JavaClient,
                 settings: Settings, worker_id: str | None = None,
                 qa_store=None, qa_embedding=None, trace_mongo_db=None) -> None:
        self.repo = repo
        self.tracked_model = UsageTrackingChatModel(inner=model)
        self.model = self.tracked_model
        self.java = java
        self.settings = settings
        self.worker_id = worker_id or f"{uuid.uuid4().hex[:8]}{time.time_ns() % 100000}"
        self.qa_store = qa_store      # B 批：Qdrant 封装（问答检索）
        self.qa_embedding = qa_embedding  # B 批：Embedding 适配器
        self._trace_mongo_db = trace_mongo_db  # E5：脱敏轨迹查询库（可空）
        self._stop = threading.Event()

    # ------------------------------------------------------------ 主循环

    def run_forever(self, poll_interval_seconds: float = 1.0) -> None:
        while not self._stop.is_set():
            worked = self.run_one()
            if not worked:
                self._stop.wait(poll_interval_seconds)

    def stop(self) -> None:
        self._stop.set()

    def run_one(self) -> bool:
        """抢占并执行一个作业。返回是否真的执行了作业。"""
        job = self.repo.claim_next(
            worker_id=self.worker_id,
            lease_seconds=self.settings.lease_seconds,
            max_attempts=self.settings.max_attempts,
        )
        if job is None:
            return False
        self._execute(job)
        return True

    # ------------------------------------------------------------ 单作业执行

    def _execute(self, job: dict[str, Any]) -> None:
        task_id = job["task_id"]
        generation = job["generation"]
        owner = self.worker_id
        # E3：一次执行尝试 = 一个 run（重试有新 run_id/attempt）；轨迹 JSONL 落盘
        run_id = uuid.uuid4().hex[:12]
        attempt = int(job.get("attempts") or 0)
        tracer = Tracer(task_id=task_id, run_id=run_id, attempt=attempt,
                        sink=self._trace_sink(task_id, run_id))
        events = EventEmitter(
            self.repo, task_id, owner, generation,
            is_cancelled=lambda: self.repo.check_cancelled(task_id),
        )
        # F05：执行门禁 + 阻塞期间续租线程——租约接管/取消即置位，流程检查点停止
        gate = ExecutionGate()
        # F05（round-3）：Deadline 上移到 _execute——流程返回后、终态提交前
        # 还能复查（结果事件持久化期间到期不得以 SUCCEEDED 提交）
        deadline = Deadline(self.settings.task_timeout_seconds)
        renew_stop = threading.Event()

        def _keep_lease():
            interval = max(self.settings.lease_seconds / 3.0, 2.0)
            while not renew_stop.is_set():
                try:
                    ok = self.repo.renew(task_id, owner=owner, generation=generation,
                                         lease_seconds=self.settings.lease_seconds)
                except Exception:
                    ok = False
                if not ok:
                    gate.trip("LEASE_LOST")
                    return
                renew_stop.wait(interval)

        keeper = threading.Thread(target=_keep_lease, name="lease-keeper", daemon=True)
        keeper.start()
        try:
            result, usage, model_name = self._run_flow(job, events, gate=gate,
                                                       deadline=deadline, tracer=tracer)
        except FlowError as exc:
            renew_stop.set()
            tracer.finalize(f"error:{exc.code}")
            self._commit_and_notify_failure(task_id, owner, generation,
                                            exc.code, str(exc), exc.retryable)
            return
        except ChatModelError as exc:
            renew_stop.set()
            code = {429: "MODEL_RATE_LIMIT"}.get(exc.status_code, "MODEL_UNAVAILABLE")
            tracer.finalize(f"error:{code}")
            self._commit_and_notify_failure(task_id, owner, generation, code,
                                            str(exc), exc.retryable)
            return
        except Exception as exc:  # 未预期错误：明确失败，不留假活作业
            renew_stop.set()
            tracer.finalize(f"error:INTERNAL_ERROR")
            self._commit_and_notify_failure(task_id, owner, generation,
                                            "INTERNAL_ERROR", f"{type(exc).__name__}: {exc}",
                                            retryable=False)
            return
        renew_stop.set()
        # F05：提交前最终门禁——租约接管/取消/超时的任务不得以 SUCCEEDED 提交
        # （结果事件持久化期间到期的 deadline 在此兜底：写入完成 ≠ 可提交成功）
        if gate.tripped:
            renew_stop.set()
            tracer.finalize(f"error:{gate.reason or 'GATE_TRIPPED'}")
            self._commit_and_notify_failure(task_id, owner, generation,
                                            gate.reason or "INTERNAL_ERROR",
                                            "执行门禁触发，本代次停止", retryable=False)
            return
        if deadline.expired:
            tracer.finalize("error:TASK_TIMEOUT")
            self._commit_and_notify_failure(task_id, owner, generation, "TASK_TIMEOUT",
                                            "任务总超时（结果写入后到期），不提交成功终态",
                                            retryable=False)
            return
        # 模型返回了答案不等于一切结束：先持久化，再走回调
        committed = self.repo.commit_success(
            task_id, owner=owner, generation=generation,
            result=result, usage=usage, model_name=model_name,
        )
        if committed is None:
            # E3：提交未生效（代次失效/任务已取消）——轨迹按真实业务结果落终态
            tracer.finalize("error:commit-rejected")
            return
        # F11：任务级用量轨迹（真实可得口径，与回调 payload 一致）
        print(f"[job-trace] usage {task_id} model={model_name} "
              f"usage={usage}", flush=True)
        tracer.finalize("ok")
        self.repo.enqueue_callback(task_id, payload={
            "taskId": task_id,
            "generation": generation,
            "status": JobStatus.SUCCEEDED,
            "result": result,
            "usage": usage,
            "modelName": model_name,
        })

    def _commit_and_notify_failure(self, task_id: str, owner: str, generation: int,
                                   code: str, message: str, retryable: bool) -> None:
        """失败提交：可重试则回队列（不回调）；终态失败持久化并回调 Java。"""
        committed = self.repo.commit_failure(
            task_id, owner=owner, generation=generation,
            code=code, message=message, retryable=retryable,
            max_attempts=self.settings.max_attempts,
        )
        if committed is None or committed["status"] != JobStatus.FAILED:
            return  # 回到队列等待重试，或代次已失效
        self.repo.enqueue_callback(task_id, payload={
            "taskId": task_id,
            "generation": generation,
            "status": JobStatus.FAILED,
            "errorCode": code,
            "errorMessage": message,
        })

    def _trace_sink(self, task_id: str, run_id: str):
        """E3/E5：JSONL 原件 + Mongo 脱敏轨迹（E5 查询集合 ai_trace_spans）。"""
        import os
        sinks = []
        trace_dir = os.environ.get("AI_TRACE_DIR", "traces")
        try:
            sinks.append(JsonlSink(f"{trace_dir}/task-{task_id}-run-{run_id}.jsonl"))
        except Exception:
            pass
        mongo_db = getattr(self, "_trace_mongo_db", None)
        if mongo_db is not None:
            from app.observability.trace import MongoTraceSink
            sinks.append(MongoTraceSink(mongo_db["ai_trace_spans"]))
        if not sinks:
            return None
        if len(sinks) == 1:
            return sinks[0]
        from app.observability.trace import CompositeSink
        return CompositeSink(*sinks)

    def _run_flow(self, job: dict[str, Any], events: EventEmitter,
                  gate: "ExecutionGate | None" = None,
                  deadline: "Deadline | None" = None,
                  tracer=None) -> tuple[dict, dict | None, str]:
        task_type = job["task_type"]
        renew = lambda: self.repo.renew(  # noqa: E731
            job["task_id"], owner=self.worker_id, generation=job["generation"],
            lease_seconds=self.settings.lease_seconds)
        if deadline is None:  # 兼容：直接调用（测试）时自建
            deadline = Deadline(self.settings.task_timeout_seconds)
        # R4：用量按任务隔离——每任务开始清零累计（流式/非流式混合时口径 partial/unknown）
        self.tracked_model.reset_usage()
        if task_type == TaskType.SUMMARY:
            ctx = FlowContext(
                model=self.model, java=self.java, events=events,
                deadline=deadline, max_messages=self.settings.summary_max_messages,
                renew_lease=renew, stop=gate, tracer=tracer,
            )
            result = run_summary_flow(task_id=job["task_id"], request=job["request"], ctx=ctx)
        elif task_type == TaskType.EXTRACT_TODOS:
            from app.flows.todos import TodosContext, run_todos_flow

            todos_ctx = TodosContext(
                model=self.model, java=self.java, events=events,
                deadline=deadline, max_messages=self.settings.summary_max_messages,
                stop=gate, tracer=tracer)
            result = run_todos_flow(task_id=job["task_id"], request=job["request"],
                                    ctx=todos_ctx)
        elif task_type == TaskType.QUESTION:
            if self.qa_store is None or self.qa_embedding is None:
                raise FlowError("INTERNAL_ERROR", "检索组件未配置（B 批组件缺失）",
                                retryable=False)
            # 授权：单会话=grantId（M3 前契约）；scope=ALL=grantIds 列表（Java 现算授权集合）
            grant_id = str(job["request"].get("grantId") or "")
            grant_ids = [str(g) for g in (job["request"].get("grantIds") or []) if str(g)]
            if not grant_id and not grant_ids:
                raise FlowError("INTERNAL_ERROR", "问答任务缺少授权 grantId", retryable=False)
            reranker = None
            if getattr(self.settings, "qa_rerank_enabled", False):
                # E1：重排接入主链（惰性加载；失败如实回退原序不计成功）
                from app.adapters.reranker import CrossEncoderReranker
                reranker = CrossEncoderReranker()
            ctx = QaContext(
                model=self.model, java=self.java, store=self.qa_store,
                embedding=self.qa_embedding, events=events, deadline=deadline,
                task_id=job["task_id"], grant_id=grant_id,
                grant_ids=grant_ids if grant_ids else None, renew_lease=renew,
                reranker=reranker,
                stop=gate, tracer=tracer,
                display_tz_offset_hours=self.settings.display_tz_offset_hours,
            )
            result = run_qa_flow(task_id=job["task_id"], request=job["request"], ctx=ctx)
        else:
            raise FlowError("INTERNAL_ERROR", f"暂不支持的任务类型: {task_type}", retryable=False)
        usage = self.tracked_model.task_usage()
        return result, usage, self.model.name()


class CallbackSender:
    """回调投递线程：从 outbox 取待投递记录 POST 给 Java，失败退避重试。"""

    def __init__(self, *, repo: JobRepository, java_base_url: str, internal_key: str,
                 service_token: str, retry_seconds: float, max_retries: int,
                 timeout_seconds: float = 10.0) -> None:
        self.repo = repo
        self.url = f"{java_base_url.rstrip('/')}/api/assistant/internal/callback"
        self.headers = {"x-internal-key": internal_key, "x-ai-service-token": service_token,
                        "Content-Type": "application/json"}
        self.retry_seconds = retry_seconds
        self.max_retries = max_retries
        self.timeout_seconds = timeout_seconds
        self._stop = threading.Event()

    def stop(self) -> None:
        self._stop.set()

    def run_forever(self, poll_interval_seconds: float = 1.0) -> None:
        import httpx

        while not self._stop.is_set():
            rec = self.repo.claim_due_callback()
            if rec is None:
                self._stop.wait(poll_interval_seconds)
                continue
            try:
                resp = httpx.post(
                    f"{self.url}/{rec['task_id']}",
                    json=rec["payload"], headers=self.headers,
                    timeout=self.timeout_seconds,
                )
                ok = resp.status_code == 200 and resp.json().get("code") == 1
                self.repo.finish_callback(rec["_id"], ok=ok, status_code=resp.status_code,
                                          retry_seconds=self.retry_seconds,
                                          max_retries=self.max_retries)
            except Exception:
                self.repo.finish_callback(rec["_id"], ok=False, status_code=None,
                                          retry_seconds=self.retry_seconds,
                                          max_retries=self.max_retries)
