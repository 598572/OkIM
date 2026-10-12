"""E3 轻量过程追踪：把一次执行串成可检查的轨迹。

设计（计划 §4 E3）：
- 每次执行尝试一个 Tracer：task_id + run_id（uuid，重试/恢复各有新 run_id）+
  attempt（作业尝试次数）；trace_id 与 run 绑定，span 携带 span_id/parent_span_id。
- 步骤（span）：检索/融合/授权回源/重排/上下文组装/模型请求/工具执行/结果校验/回调；
  未执行的分支以 mark_skipped 明确记录（不补造空轨迹）。
- 默认脱敏：正文、完整提示词、令牌、请求头不进轨迹；仅计数、ID、耗时、枚举、
  状态、错误类型。合成语料实验模式（capture_content=True）才允许保存原文与模型输入。
- 写出永不抛异常：sink 失败只降级完整性（degraded + dropped 计数），不阻塞业务；
  完整性状态随轨迹落盘，缺失/降级的轨迹不得判为证据完整。
- eval/trace_report.py（本文件 build_report/format_report）按任务整理轨迹，
  并检测同 run 混入其他任务记录的串号。
"""

from __future__ import annotations

import json
import time
import uuid
from pathlib import Path
from typing import Any

# 默认脱敏黑名单：这些键的值不得进入轨迹（合成模式除外）
_CONTENT_KEYS = {
    "content", "prompt", "messages", "body", "answer", "text", "question",
    "history", "result", "drafts", "summary", "password", "token", "authorization",
}


def _now_ms() -> int:
    return time.time_ns() // 1_000_000


def _clean_attrs(attrs: dict[str, Any], capture_content: bool) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for key, value in attrs.items():
        if not capture_content and key.lower() in _CONTENT_KEYS:
            out[key] = f"<redacted:{type(value).__name__}>"
            continue
        if isinstance(value, (str, int, float, bool)) or value is None:
            text = str(value)
            out[key] = text if len(text) <= 200 else text[:200] + "…"
        elif isinstance(value, (list, tuple)):
            out[key] = [str(v) for v in value[:20]]
        elif isinstance(value, dict):
            out[key] = {str(k)[:40]: str(v)[:40] for k, v in list(value.items())[:10]}
        else:
            out[key] = f"<{type(value).__name__}>"
    return out


class ListSink:
    """测试/内存用：直接留存记录。"""

    def __init__(self) -> None:
        self.spans: list[dict[str, Any]] = []
        self.events: list[dict[str, Any]] = []

    def write_span(self, record: dict[str, Any]) -> None:
        self.spans.append(record)

    def write_event(self, record: dict[str, Any]) -> None:
        self.events.append(record)

    def dump(self) -> dict[str, Any]:
        return {"spans": self.spans, "events": self.events}


class JsonlSink(ListSink):
    """实验原件：JSON Lines 追加写（每行一个 span/event），同时留内存副本。"""

    def __init__(self, path: Path | str) -> None:
        super().__init__()
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)

    def write_span(self, record: dict[str, Any]) -> None:
        with open(self.path, "a", encoding="utf-8") as f:
            f.write(json.dumps(record, ensure_ascii=False, default=str) + "\n")
        super().write_span(record)

    def write_event(self, record: dict[str, Any]) -> None:
        with open(self.path, "a", encoding="utf-8") as f:
            f.write(json.dumps(record, ensure_ascii=False, default=str) + "\n")
        super().write_event(record)


class MongoTraceSink:
    """E5 查询存储：脱敏轨迹写 Mongo（有界缓冲 + 有限重试 + 丢弃计数）。

    在线使用；无 Mongo 环境（离线测试）自动退化为丢弃并暴露 degraded。
    """

    SCHEMA_VERSION = 1

    def __init__(self, collection=None, buffer_cap: int = 1000, max_retry: int = 3) -> None:
        self.collection = collection
        self.buffer_cap = buffer_cap
        self.max_retry = max_retry
        self.dropped = 0
        self.last_success_at: int | None = None
        self.last_error: str | None = None
        self._buffer: list[dict[str, Any]] = []

    def _enqueue(self, record: dict[str, Any]) -> None:
        if len(self._buffer) >= self.buffer_cap:
            self.dropped += 1  # 有界缓冲：观测故障不得拖垮内存
            return
        self._buffer.append(record)

    def write_span(self, record: dict[str, Any]) -> None:
        record = dict(record, schema_version=self.SCHEMA_VERSION, kind="span")
        self._enqueue(record)
        self.flush()

    def write_event(self, record: dict[str, Any]) -> None:
        record = dict(record, schema_version=self.SCHEMA_VERSION, kind="event")
        self._enqueue(record)
        self.flush()

    def flush(self) -> bool:
        if self.collection is None:
            if self._buffer:
                self.dropped += len(self._buffer)
                self._buffer.clear()
                self.last_error = "collection unavailable"
            return False
        for attempt in range(self.max_retry):
            try:
                docs = list(self._buffer)
                if docs:
                    self.collection.insert_many(docs, ordered=False)
                self._buffer.clear()
                self.last_success_at = _now_ms()
                return True
            except Exception as exc:  # 有限重试后放弃，计数暴露
                self.last_error = f"{type(exc).__name__}: {exc}"
        self.dropped += len(self._buffer)
        self._buffer.clear()
        return False


class CompositeSink:
    """组合写入器（P1-5b）：聚合子写入器的丢弃/成功状态——
    任一子写入器丢弃时 integrity 必须如实报 degraded，不得报 complete。"""

    def __init__(self, *sinks: Any) -> None:
        self.sinks = sinks

    @property
    def dropped(self) -> int:
        return sum(getattr(s, "dropped", 0) for s in self.sinks)

    @property
    def last_success_at(self) -> int | None:
        stamps = [getattr(s, "last_success_at", None) for s in self.sinks]
        stamps = [t for t in stamps if t is not None]
        return max(stamps) if stamps else None

    def write_span(self, record: dict[str, Any]) -> None:
        for s in self.sinks:
            try:
                s.write_span(record)
            except Exception:  # 单子写入器失败不拖垮其余（计数在子器内部累加）
                pass

    def write_event(self, record: dict[str, Any]) -> None:
        for s in self.sinks:
            try:
                s.write_event(record)
            except Exception:
                pass


class _SpanCtx:
    def __init__(self, tracer: "Tracer", record: dict[str, Any]) -> None:
        self.tracer = tracer
        self.record = record

    def attr(self, key: str, value: Any) -> None:
        self.record["attrs"][key] = value

    @property
    def span_id(self) -> str:
        return self.record["span_id"]

    def __enter__(self) -> "_SpanCtx":
        return self

    def __exit__(self, exc_type, exc, tb) -> bool:
        if exc_type is not None:
            self.record["status"] = "error"
            self.record["error"] = f"{exc_type.__name__}: {exc}"
        self.record["duration_ms"] = max(0, _now_ms() - self.record["started_at"])
        self.tracer._emit("span", dict(self.record))
        self.tracer._open.pop(self.record["span_id"], None)
        return False  # 不吞业务异常

    def close(self, *, status: str = "ok") -> None:
        """手动结束 span（操作先做、span 后登记的旧调用方迁移用）。

        P1-5a：0~1ms 假耗时根因是 span 包住的是属性登记而非操作——
        新代码应直接用 with 包住操作本体；close 供渐进迁移。
        """
        self.record["status"] = status
        self.record["duration_ms"] = max(0, _now_ms() - self.record["started_at"])
        self.tracer._emit("span", dict(self.record))
        self.tracer._open.pop(self.record["span_id"], None)


class Tracer:
    """单次执行尝试的轨迹（上下文管理器：with 结束时保证 span 落盘）。"""

    def __init__(self, *, task_id: str, run_id: str, attempt: int, sink: Any,
                 capture_content: bool = False) -> None:
        self.task_id = task_id
        self.run_id = run_id
        self.attempt = attempt
        self.trace_id = uuid.uuid4().hex
        self._sink = sink
        self._capture = capture_content
        self._open: dict[str, _SpanCtx] = {}
        self._written = 0
        self._dropped = 0
        self._last_error: str | None = None
        self._final_status: str | None = None
        if sink is None:
            # 允许 None sink（纯关闭追踪），全部操作变 no-op
            self._sink = _NullSink()

    def integrity(self) -> dict[str, Any]:
        status = "complete"
        sink_dropped = getattr(self._sink, "dropped", 0)
        if self._dropped or sink_dropped:
            status = "degraded"
        return {"status": status, "spans": self._written, "dropped": self._dropped,
                "sink_dropped": sink_dropped, "last_error": self._last_error,
                "last_success_at": getattr(self._sink, "last_success_at", None)}

    def span(self, name: str, parent: "_SpanCtx | None" = None, **attrs: Any) -> _SpanCtx:
        record = {
            "trace_id": self.trace_id,
            "span_id": uuid.uuid4().hex[:16],
            "parent_span_id": parent.span_id if parent is not None else None,
            "task_id": self.task_id,
            "run_id": self.run_id,
            "attempt": self.attempt,
            "name": name,
            "status": "ok",
            "error": None,
            "started_at": _now_ms(),
            "duration_ms": 0,
            "attrs": _clean_attrs(attrs, self._capture),
        }
        ctx = _SpanCtx(self, record)
        self._open[record["span_id"]] = ctx
        return ctx

    def mark_skipped(self, name: str, parent: "_SpanCtx | None" = None,
                     **attrs: Any) -> None:
        """未执行分支显式留痕（不补造空轨迹冒充执行）。"""
        attrs = dict(attrs)
        with self.span(name, parent=parent, **attrs) as sp:
            sp.record["status"] = "skipped"

    def _emit(self, kind: str, record: dict[str, Any]) -> None:
        """写出兜底：sink 失败不抛、只降级完整性（业务不被观测故障拖垮）。"""
        try:
            if kind == "span":
                self._sink.write_span(record)
            else:
                self._sink.write_event(record)
            self._written += 1
        except Exception as exc:
            self._dropped += 1
            self._last_error = f"{type(exc).__name__}: {exc}"

    def event(self, name: str, **attrs: Any) -> None:
        self._emit("event", {
            "trace_id": self.trace_id,
            "task_id": self.task_id,
            "run_id": self.run_id,
            "attempt": self.attempt,
            "name": name,
            "at": _now_ms(),
            "attrs": _clean_attrs(attrs, self._capture),
        })

    def finalize(self, status: str) -> dict[str, Any]:
        self._final_status = status
        info = self.integrity()
        self.event("finalize", status=status, **{k: v for k, v in info.items()
                                                 if k != "status"})
        return info

    def __enter__(self) -> "Tracer":
        return self

    def __exit__(self, exc_type, exc, tb) -> bool:
        if exc_type is not None:
            self.event("trace_aborted", error=f"{exc_type.__name__}: {exc}")
        return False


class _NullSink:
    def write_span(self, record): pass
    def write_event(self, record): pass
    dropped = 0
    last_success_at = None


# ------------------------------------------------------ 按任务整理（eval 用）

def build_report(paths: list[Path | str]) -> dict[str, list[dict[str, Any]]]:
    """把 JSONL 轨迹按 task_id 整理；同 run 混入其他任务的记录 → contaminated。"""
    tasks: dict[str, list[dict[str, Any]]] = {}
    runs: dict[str, dict[str, Any]] = {}
    for path in paths:
        for line in Path(path).read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line:
                continue
            rec = json.loads(line)
            task_id = rec.get("task_id")
            run_id = rec.get("run_id")
            run = runs.setdefault(run_id, {
                "task_id": task_id, "attempt": rec.get("attempt"),
                "trace_id": rec.get("trace_id"), "span_names": [], "integrity": "complete",
                "spans": [], "events": 0,
            })
            if run["task_id"] != task_id:
                run["integrity"] = "contaminated"
            if rec.get("name") and rec.get("span_id"):
                run["span_names"].append(rec["name"])
                run["spans"].append(rec)
            else:
                run["events"] += 1
    for run in runs.values():
        tasks.setdefault(run["task_id"], []).append(run)
    return tasks


def format_report(report: dict[str, list[dict[str, Any]]]) -> str:
    lines: list[str] = []
    for task_id in sorted(report):
        for run in report[task_id]:
            lines.append(
                f"task={task_id} run={run['trace_id']} attempt={run['attempt']} "
                f"integrity={run['integrity']} events={run['events']}")
            for sp in run["spans"]:
                err = f" error={sp['error']}" if sp.get("error") else ""
                lines.append(
                    f"  - {sp['name']} [{sp['status']}] {sp['duration_ms']}ms{err}")
    return "\n".join(lines)
