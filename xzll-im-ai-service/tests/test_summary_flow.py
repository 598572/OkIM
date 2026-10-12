"""总结流程测试：分段纯函数、端到端流程、超长范围、空范围、取消。"""

from __future__ import annotations

import pytest

from app.adapters.chat import FakeChatModel
from app.flows.base import Deadline, EventEmitter, FlowError
from app.flows.summary import PROMPT_VERSION, run_summary_flow, segment_messages
from app.worker.lease_worker import LeaseWorker
from tests.conftest import FakeJavaClient, make_msg


def build_ctx(java, repo, task_id, model=None, max_messages=500):
    generation = repo.get(task_id)["generation"]
    events = EventEmitter(repo, task_id, repo.get(task_id)["lease"]["owner"], generation,
                          is_cancelled=lambda: repo.check_cancelled(task_id))
    from app.flows.summary import FlowContext

    return FlowContext(model=model or FakeChatModel(), java=java, events=events,
                       deadline=Deadline(30), max_messages=max_messages)


class TestSegment:
    def test_segments_by_time_gap(self):
        msgs = [make_msg("a", 0, "你好"), make_msg("b", 1, "在吗"),
                make_msg("c", 3 * 60 * 60 * 1000, "下午聊")]
        segs = segment_messages(msgs)
        assert len(segs) == 2
        assert [m["msgId"] for m in segs[0]] == ["a", "b"]
        assert [m["msgId"] for m in segs[1]] == ["c"]

    def test_segments_by_char_budget(self):
        msgs = [make_msg(str(i), i, "字" * 4000) for i in range(3)]
        segs = segment_messages(msgs)
        assert len(segs) == 3  # 4000+4000 > 6000 → 每条一段

    def test_empty_input(self):
        assert segment_messages([]) == []


class TestFlowEndToEnd:
    def _submit(self, repo, java, task_id="t-1"):
        repo.submit(task_id=task_id, task_type="SUMMARY", mode="PERSONAL",
                    request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100})
        job = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        return job

    def test_summary_success_records_result_and_usage(self, repo):
        java = FakeJavaClient([
            make_msg("m1", 1000, "周六出发，预算300"),
            make_msg("m2", 2000, "好的", fmt=1),
            make_msg("m3", 3000, "[图片]", fmt=4),  # 非文本，登记不处理
        ])
        job = self._submit(repo, java)
        ctx = build_ctx(java, repo, job["task_id"])
        result = run_summary_flow(task_id=job["task_id"],
                                  request=job["request"], ctx=ctx)
        assert result["empty"] is False
        assert result["inputs"]["text_count"] == 2
        assert result["inputs"]["non_text_count"] == 1
        assert result["inputs"]["prompt_version"] == PROMPT_VERSION
        assert len(result["summary"]) > 0

    def test_empty_range_returns_explicit_empty(self, repo):
        java = FakeJavaClient([])
        job = self._submit(repo, java)
        ctx = build_ctx(java, repo, job["task_id"])
        result = run_summary_flow(task_id=job["task_id"],
                                  request=job["request"], ctx=ctx)
        assert result["empty"] is True
        assert "没有可总结" in result["summary"]

    def test_range_too_large_rejected_not_truncated(self, repo):
        java = FakeJavaClient([make_msg(f"m{i}", i, "内容") for i in range(50)])
        job = self._submit(repo, java)
        ctx = build_ctx(java, repo, job["task_id"], max_messages=10)
        with pytest.raises(FlowError) as exc:
            run_summary_flow(task_id=job["task_id"], request=job["request"], ctx=ctx)
        assert exc.value.code == "RANGE_TOO_LARGE"
        assert not exc.value.retryable

    def test_cancellation_stops_flow(self, repo):
        java = FakeJavaClient([make_msg("m1", 1, "内容")])
        job = self._submit(repo, java)
        ctx = build_ctx(java, repo, job["task_id"])
        ctx.events.is_cancelled = lambda: True  # 注入取消
        with pytest.raises(FlowError) as exc:
            run_summary_flow(task_id=job["task_id"], request=job["request"], ctx=ctx)
        assert exc.value.code == "CANCELLED"

    def test_lease_lost_stops_flow(self, repo):
        java = FakeJavaClient([make_msg("m1", 1, "内容")])
        job = self._submit(repo, java)
        ctx = build_ctx(java, repo, job["task_id"])
        ctx._renew = lambda: False  # 租约被其他执行器接管
        ctx.renew_interval_seconds = 0.0
        with pytest.raises(FlowError) as exc:
            run_summary_flow(task_id=job["task_id"], request=job["request"], ctx=ctx)
        assert exc.value.code == "LEASE_LOST"


class TestWorkerExecution:
    def test_worker_executes_and_commits(self, repo):
        java = FakeJavaClient([make_msg("m1", 1, "周六出发，预算300")])
        repo.submit(task_id="t-1", task_type="SUMMARY", mode="PERSONAL",
                    request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100})
        worker = LeaseWorker(repo=repo, model=FakeChatModel(),
                             java=java, settings=_settings())
        assert worker.run_one() is True
        doc = repo.get("t-1")
        assert doc["status"] == "SUCCEEDED"
        assert doc["result"]["inputs"]["text_count"] == 1
        assert doc["model_name"] == "fake-chat"
        # 回调已入 outbox
        rec = repo.claim_due_callback()
        assert rec is not None
        assert rec["payload"]["taskId"] == "t-1"
        assert rec["payload"]["status"] == "SUCCEEDED"

    def test_worker_retries_model_failure_then_succeeds(self, repo):
        java = FakeJavaClient([make_msg("m1", 1, "内容")])
        repo.submit(task_id="t-1", task_type="SUMMARY", mode="PERSONAL",
                    request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100})
        model = FakeChatModel(fail_times=1)  # 第一次 429
        worker = LeaseWorker(repo=repo, model=model, java=java, settings=_settings())
        assert worker.run_one() is True
        doc = repo.get("t-1")
        assert doc["status"] == "PENDING"  # 可重试错误回队列
        assert doc["events"][-1]["data"]["code"] == "MODEL_RATE_LIMIT"
        assert worker.run_one() is True  # 第二次成功
        assert repo.get("t-1")["status"] == "SUCCEEDED"

    def test_worker_marks_range_too_large_failed(self, repo):
        java = FakeJavaClient([make_msg(f"m{i}", i, "内容") for i in range(20)])
        repo.submit(task_id="t-1", task_type="SUMMARY", mode="PERSONAL",
                    request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100})
        worker = LeaseWorker(repo=repo, model=FakeChatModel(), java=java,
                             settings=_settings(max_messages=5))
        worker.run_one()
        doc = repo.get("t-1")
        assert doc["status"] == "FAILED"
        assert doc["error"]["code"] == "RANGE_TOO_LARGE"

    def test_worker_idle_when_no_jobs(self, repo):
        worker = LeaseWorker(repo=repo, model=FakeChatModel(),
                             java=FakeJavaClient(), settings=_settings())
        assert worker.run_one() is False


def _settings(max_messages=500):
    from app.config import Settings

    return Settings(summary_max_messages=max_messages)


class _EmptyStreamModel:
    """段小结（complete）正常、合并流式（stream）恒空。

    复现 2026-10-05 生产实录：供应商对 merge 类 prompt 稳定返回空流
    （智谱/DeepSeek 均复现），段小结本身已成功。
    """

    def name(self) -> str:
        return "empty-stream-fake"

    def complete(self, messages, tools=None, stop_check=None):
        from app.adapters.chat import ChatCompletion, Usage

        text = "周六出发，预算300；记得带水和背包"
        return ChatCompletion(
            text=text,
            usage=Usage(prompt_tokens=1, completion_tokens=len(text), total_tokens=None),
            model=self.name(), latency_ms=1)

    def stream(self, messages, stop_check=None):
        return iter([])


class TestMergeDegradation:
    def test_merge_empty_stream_falls_back_to_segment_summaries(self, repo):
        """合并流空时降级用段小结拼接，不静默返回空总结。"""
        from tests.conftest import FakeJavaClient, make_msg

        java = FakeJavaClient([make_msg("m1", 1000, "周六出发，预算300")])
        repo.submit(task_id="t-deg", task_type="SUMMARY", mode="PERSONAL",
                    request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100})
        job = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        ctx = build_ctx(java, repo, job["task_id"], model=_EmptyStreamModel())
        result = run_summary_flow(task_id=job["task_id"],
                                  request=job["request"], ctx=ctx)
        assert result["empty"] is False
        # 降级后有可用内容（段小结文本），不是空串
        assert len(result["summary"]) > 0
        # 降级发生必须留痕（inputs.degraded），供前端/日志可观测
        assert result["inputs"].get("merge_degraded") is True


class TestCitationHygiene:
    """引用卫生（round-3 收尾）：merge 产出的编造/段落号引用不得进入最终返回值。"""

    def test_unmapped_citations_stripped_from_return_value(self, repo):
        """run_summary_flow 的返回 summary 必须已净化（r3c-Q23 回归：
        此前 finalize 只净化了 result 事件、返回值仍是脏文本）。"""
        from app.adapters.chat import ChatCompletion, ChatMessage, Usage

        class ScriptModel:
            def name(self):
                return "script"

            def complete(self, messages, tools=None, stop_check=None):
                return ChatCompletion(text="段小结 [msg:m1]", model="script",
                                      usage=Usage(10, 5, 15), latency_ms=1)

            def stream(self, messages, stop_check=None):
                # 模型幻觉：把人名/段落写成引用 ID（输入里只有 m1/m2）
                yield "总结 [msg:m1] 与 [msg:fake-01] [msg:段落2]"
                yield " 结尾 [msg:m2]。"

        java = FakeJavaClient([
            make_msg("m1", 1000, "周六出发"),
            make_msg("m2", 2000, "好的"),
        ])
        job = TestFlowEndToEnd._submit(self, repo, java)
        ctx = build_ctx(java, repo, job["task_id"], model=ScriptModel())
        result = run_summary_flow(task_id=job["task_id"],
                                  request=job["request"], ctx=ctx)
        assert "[msg:m1]" in result["summary"], "获准来源引用保留"
        assert "[msg:m2]" in result["summary"], "获准来源引用保留"
        assert "fake-01" not in result["summary"], "编造引用从返回值剔除"
        assert "段落2" not in result["summary"], "段落号引用从返回值剔除"
