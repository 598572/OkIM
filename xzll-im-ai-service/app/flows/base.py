"""流程公共设施：事件发射、错误类型、Java 取数客户端契约。"""

from __future__ import annotations

import time
from typing import Any, Callable


class FlowError(RuntimeError):
    def __init__(self, code: str, message: str, *, retryable: bool = False):
        super().__init__(message)
        self.code = code
        self.retryable = retryable


class EventEmitter:
    """把流程事件写入作业文档（仅当前代次持有者可写）。

    seq 单调递增；文本增量同时累积进 stream_text 供断流重连快照。
    返回 False 表示作业已被取消或代次失效，流程应尽快停止。
    """

    def __init__(self, repo, task_id: str, owner: str, generation: int,
                 is_cancelled: Callable[[], bool]) -> None:
        self.repo = repo
        self.task_id = task_id
        self.owner = owner
        self.generation = generation
        self.is_cancelled = is_cancelled
        self.seq = 0
        self._stream = ""

    def emit(self, type_: str, data: dict[str, Any], *, stream_delta: str | None = None) -> bool:
        self.seq += 1
        payload = {"taskId": self.task_id, "generation": self.generation,
                   "seq": self.seq, **data}
        if stream_delta is not None:
            self._stream += stream_delta
        return self.repo.append_event(
            self.task_id, owner=self.owner, generation=self.generation,
            event={"type": type_, "seq": self.seq, "at_ms": int(time.time() * 1000),
                   "data": payload},
            stream_text=self._stream if stream_delta is not None else None,
        )

    def status(self, status: str) -> bool:
        return self.emit("status", {"status": status})

    def text_delta(self, delta: str) -> bool:
        return self.emit("text_delta", {"delta": delta}, stream_delta=delta)

    @property
    def stream_text(self) -> str:
        return self._stream


class Deadline:
    """任务级超时；流程在循环点检查，超时抛 FlowError(MODEL_TIMEOUT 之外的总体超时)。"""

    def __init__(self, timeout_seconds: float) -> None:
        self.deadline = time.monotonic() + timeout_seconds

    @property
    def expired(self) -> bool:
        return time.monotonic() > self.deadline

    def check(self) -> None:
        if self.expired:
            raise FlowError("TASK_TIMEOUT", "任务总超时", retryable=False)


def build_stop_check(ctx) -> "Callable[[], bool]":
    """F05（round-3）：适配器重试的停止源——取消/超时/租约接管任一触发，
    适配器内部的后续 HTTP 重试必须停止（不要求撤回已发出的请求）。"""

    def _check() -> bool:
        stop = getattr(ctx, "stop", None)
        if stop is not None and stop.tripped:
            return True
        if ctx.deadline.expired:
            return True
        return bool(ctx.events.is_cancelled())

    return _check


class ExecutionGate:
    """执行门禁（REWORK round-2 F05）。

    取消 / 超时 / 租约接管任一触发后置位；流程在关键检查点（模型返回后、
    每次工具执行前、最终产出前）调用 check()，触发即抛 FlowError 停止——
    失效 worker 不得继续取数、调用模型或产出答案。
    """

    def __init__(self) -> None:
        self._reason: str | None = None

    def trip(self, reason: str) -> None:
        """置位（幂等；首个原因保留）。"""
        if self._reason is None:
            self._reason = reason

    @property
    def tripped(self) -> bool:
        return self._reason is not None

    @property
    def reason(self) -> str | None:
        return self._reason

    def check(self) -> None:
        if self._reason == "LEASE_LOST":
            raise FlowError("LEASE_LOST", "租约已被其他执行器接管，本代次停止",
                            retryable=False)
        if self._reason == "CANCELLED":
            raise FlowError("CANCELLED", "任务已取消", retryable=False)
        if self._reason == "TIMEOUT":
            raise FlowError("TIMEOUT", "任务执行超时", retryable=False)
        if self._reason is not None:
            raise FlowError("INTERNAL_ERROR", f"执行已停止: {self._reason}",
                            retryable=False)
