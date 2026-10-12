"""E3 轻量过程追踪测试：字段完整性、脱敏、隔离、写出失败降级、按任务整理。"""

from __future__ import annotations

import json

import pytest

from app.observability.trace import (
    JsonlSink,
    ListSink,
    Tracer,
    build_report,
    format_report,
)


class TestTracer:
    def test_span_records_fields_and_duration(self):
        sink = ListSink()
        with Tracer(task_id="t-1", run_id="r-1", attempt=0, sink=sink) as tr:
            with tr.span("retrieve", channel="dual") as sp:
                sp.attr("candidates", 12)
            tr.event("model_call", model="deepseek-chat", prompt_version="qa-v2.0",
                     completeness="complete")
        spans = sink.spans
        assert [s["name"] for s in spans] == ["retrieve"]
        ev = [e for e in sink.events if e["name"] == "model_call"]
        assert ev and ev[0]["attrs"]["model"] == "deepseek-chat"
        s = spans[0]
        for key in ("trace_id", "span_id", "parent_span_id", "task_id", "run_id",
                    "attempt", "name", "status", "started_at", "duration_ms"):
            assert key in s, f"span 缺字段 {key}"
        assert s["task_id"] == "t-1" and s["run_id"] == "r-1" and s["attempt"] == 0
        assert s["status"] == "ok"
        assert isinstance(s["duration_ms"], int) and s["duration_ms"] >= 0

    def test_error_and_skipped_status(self):
        sink = ListSink()
        with Tracer(task_id="t-1", run_id="r-1", attempt=0, sink=sink) as tr:
            with pytest.raises(ValueError):
                with tr.span("model_request"):
                    raise ValueError("boom")
            tr.mark_skipped("rerank", reason="disabled-by-config")
        by_name = {s["name"]: s for s in sink.spans}
        assert by_name["model_request"]["status"] == "error"
        assert "boom" in by_name["model_request"]["error"]
        assert by_name["rerank"]["status"] == "skipped"
        assert by_name["rerank"]["attrs"]["reason"] == "disabled-by-config"

    def test_parent_span_linkage(self):
        sink = ListSink()
        with Tracer(task_id="t-1", run_id="r-1", attempt=0, sink=sink) as tr:
            with tr.span("execute") as root:
                with tr.span("retrieve", parent=root):
                    pass
        # 上下文管理器内层先退出：落盘顺序为 [child, root]
        child, root = sink.spans[0], sink.spans[1]
        assert child["name"] == "retrieve" and root["name"] == "execute"
        assert child["parent_span_id"] == root["span_id"]
        assert child["trace_id"] == root["trace_id"]

    def test_no_message_content_by_default(self):
        """默认脱敏：正文/完整提示词/令牌不得进入轨迹。"""
        sink = ListSink()
        secret = "我明天十点前交压测报告"
        with Tracer(task_id="t-1", run_id="r-1", attempt=0, sink=sink) as tr:
            with tr.span("retrieve"):
                tr.event("tool_result", content=secret, keyword="压测", count=1)
        line = json.dumps(sink.dump(), ensure_ascii=False)
        assert secret not in line, "消息正文不得进入默认轨迹"
        assert "压测" in line, "检索关键词（非正文）允许保留"

    def test_synthetic_mode_allows_content(self):
        sink = ListSink()
        secret = "SYNTHETIC-ORIGINAL"
        with Tracer(task_id="t-1", run_id="r-1", attempt=0, sink=sink,
                    capture_content=True) as tr:
            tr.event("model_input", content=secret)
        assert secret in json.dumps(sink.dump(), ensure_ascii=False)

    def test_isolation_between_tasks(self):
        """不同任务/重试不串记录：span 归属各自的 task_id/trace_id。"""
        s1, s2 = ListSink(), ListSink()
        with Tracer(task_id="t-1", run_id="r-1", attempt=0, sink=s1) as tr1:
            with tr1.span("retrieve"):
                pass
        with Tracer(task_id="t-2", run_id="r-2", attempt=1, sink=s2) as tr2:
            with tr2.span("retrieve"):
                pass
        assert s1.spans[0]["task_id"] == "t-1"
        assert s2.spans[0]["task_id"] == "t-2"
        assert s1.spans[0]["trace_id"] != s2.spans[0]["trace_id"]
        assert s2.spans[0]["attempt"] == 1

    def test_sink_failure_never_raises_but_exposes_loss(self):
        class BoomSink(ListSink):
            def write_span(self, record):
                raise RuntimeError("mongo down")

            def write_event(self, record):
                raise RuntimeError("mongo down")

        sink = BoomSink()
        with Tracer(task_id="t-1", run_id="r-1", attempt=0, sink=sink) as tr:
            with tr.span("retrieve"):
                pass
            assert tr.integrity()["status"] == "degraded"
            assert tr.integrity()["dropped"] >= 1
            # 追踪写出失败不改变业务结果（不抛异常即通过）


class TestJsonlSink:
    def test_jsonl_roundtrip(self, tmp_path):
        path = tmp_path / "trace.jsonl"
        sink = JsonlSink(path)
        with Tracer(task_id="t-9", run_id="r-9", attempt=0, sink=sink) as tr:
            with tr.span("execute"):
                with tr.span("retrieve", parent=None):
                    pass
        lines = [json.loads(l) for l in path.read_text().splitlines() if l]
        assert len(lines) == 2
        assert {l["name"] for l in lines} == {"execute", "retrieve"}

    def test_report_regroups_by_task(self, tmp_path):
        """两条真实轨迹（不同任务）可按任务独立整理，不串记录。"""
        p1, p2 = tmp_path / "a.jsonl", tmp_path / "b.jsonl"
        with Tracer(task_id="t-a", run_id="r-a", attempt=0, sink=JsonlSink(p1)) as tr:
            with tr.span("execute"):
                with tr.span("tool_exec", parent=None, call_id="c1"):
                    pass
        with Tracer(task_id="t-b", run_id="r-b", attempt=0, sink=JsonlSink(p2)) as tr:
            tr.mark_skipped("tool_exec", reason="zero-tool-calls")
        report = build_report([p1, p2])
        assert set(report.keys()) == {"t-a", "t-b"}
        assert sorted(report["t-a"][0]["span_names"]) == ["execute", "tool_exec"]
        assert report["t-b"][0]["span_names"] == ["tool_exec"]
        text = format_report(report)
        assert "t-a" in text and "t-b" in text
        assert "skipped" in text

    def test_report_detects_cross_task_contamination(self, tmp_path):
        """同一 run 内混入其他任务的 span → 完整性标脏（防串记录）。"""
        path = tmp_path / "bad.jsonl"
        sink = JsonlSink(path)
        with Tracer(task_id="t-1", run_id="r-1", attempt=0, sink=sink) as tr:
            with tr.span("execute"):
                pass
        # 人为注入串号记录
        bad = dict(sink.spans[0])
        bad["span_id"] = "other"
        bad["task_id"] = "t-other"
        with open(path, "a") as f:
            f.write(json.dumps(bad, ensure_ascii=False) + "\n")
        report = build_report([path])
        assert report["t-1"][0]["integrity"] == "contaminated"
