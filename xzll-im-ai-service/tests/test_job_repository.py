"""作业仓库测试：幂等提交、冲突、租约抢占、代次守卫、取消、回调 outbox。"""

from __future__ import annotations

import pytest

from app.models.jobs import JobStatus
from app.store.job_repository import JobConflictError, request_hash


def submit_args(task_id="t-1"):
    return dict(task_id=task_id, task_type="SUMMARY", mode="PERSONAL",
                request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100})


class TestSubmit:
    def test_submit_creates_pending_job(self, repo):
        job, created = repo.submit(**submit_args())
        assert created is True
        assert job["status"] == JobStatus.PENDING
        assert job["generation"] == 0
        assert job["_id"] == "t-1"

    def test_same_id_same_request_reuses_job(self, repo):
        first, created1 = repo.submit(**submit_args())
        second, created2 = repo.submit(**submit_args())
        assert created1 and not created2
        assert first["_id"] == second["_id"]

    def test_same_id_different_request_conflicts(self, repo):
        repo.submit(**submit_args())
        other = submit_args()
        other["request"] = {**other["request"], "rangeEndMs": 999}
        with pytest.raises(JobConflictError):
            repo.submit(**other)

    def test_request_hash_is_order_insensitive(self):
        a = request_hash({"x": 1, "y": "a"})
        b = request_hash({"y": "a", "x": 1})
        assert a == b


class TestLease:
    def test_claim_transitions_to_running_and_bumps_generation(self, repo):
        repo.submit(**submit_args())
        job = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        assert job is not None
        assert job["status"] == JobStatus.RUNNING
        assert job["generation"] == 1
        assert job["lease"]["owner"] == "w1"
        assert job["attempt_count"] == 1

    def test_claim_excludes_running_with_valid_lease(self, repo):
        repo.submit(**submit_args())
        first = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        second = repo.claim_next(worker_id="w2", lease_seconds=30, max_attempts=3)
        assert first is not None and second is None

    def test_expired_lease_is_reclaimable(self, repo):
        repo.submit(**submit_args())
        first = repo.claim_next(worker_id="w1", lease_seconds=0.0, max_attempts=3)
        # lease_seconds=0 → 租约立即过期（expires_at_ms=now）
        import time

        time.sleep(0.01)
        second = repo.claim_next(worker_id="w2", lease_seconds=30, max_attempts=3)
        assert first is not None and second is not None
        assert second["generation"] == 2

    def test_old_generation_cannot_commit_success(self, repo):
        repo.submit(**submit_args())
        old = repo.claim_next(worker_id="w1", lease_seconds=0.0, max_attempts=3)
        import time

        time.sleep(0.01)
        new = repo.claim_next(worker_id="w2", lease_seconds=30, max_attempts=3)
        stale = repo.commit_success(old["task_id"], owner="w1",
                                    generation=old["generation"],
                                    result={"summary": "旧结果"}, usage=None,
                                    model_name="fake")
        assert stale is None  # 旧代次提交被拒
        current = repo.get("t-1")
        assert current["status"] == JobStatus.RUNNING
        assert current["generation"] == new["generation"]

    def test_new_generation_commit_succeeds(self, repo):
        repo.submit(**submit_args())
        job = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        committed = repo.commit_success("t-1", owner="w1", generation=job["generation"],
                                        result={"summary": "s"}, usage={"total_tokens": 5},
                                        model_name="fake")
        assert committed is not None
        assert committed["status"] == JobStatus.SUCCEEDED
        assert committed["result"]["summary"] == "s"

    def test_renew_requires_same_owner_and_generation(self, repo):
        repo.submit(**submit_args())
        job = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        assert repo.renew_lease("t-1", owner="w1", generation=job["generation"],
                                lease_seconds=60)
        assert not repo.renew_lease("t-1", owner="w2", generation=job["generation"],
                                    lease_seconds=60)

    def test_failed_retryable_returns_to_pending_then_exhausts(self, repo):
        repo.submit(**submit_args())
        job = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        doc = repo.commit_failure("t-1", owner="w1", generation=job["generation"],
                                  code="MODEL_RATE_LIMIT", message="429",
                                  retryable=True, max_attempts=3)
        assert doc["status"] == JobStatus.PENDING
        # 第二次失败（attempts=2 < 3）仍可重试
        job2 = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        doc2 = repo.commit_failure("t-1", owner="w1", generation=job2["generation"],
                                   code="MODEL_RATE_LIMIT", message="429",
                                   retryable=True, max_attempts=3)
        assert doc2["status"] == JobStatus.PENDING
        # 第三次失败（attempts=3 == 3）落明确失败
        job3 = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        doc3 = repo.commit_failure("t-1", owner="w1", generation=job3["generation"],
                                   code="MODEL_RATE_LIMIT", message="429",
                                   retryable=True, max_attempts=3)
        assert doc3["status"] == JobStatus.FAILED
        assert doc3["error"]["code"] == "MODEL_RATE_LIMIT"

    def test_failed_non_retryable_fails_immediately(self, repo):
        repo.submit(**submit_args())
        job = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        doc = repo.commit_failure("t-1", owner="w1", generation=job["generation"],
                                  code="RANGE_TOO_LARGE", message="太大",
                                  retryable=False, max_attempts=3)
        assert doc["status"] == JobStatus.FAILED
        # 终态失败必须发出 error 事件（契约 §1），且 seq 在既有事件之后
        error_events = [e for e in doc["events"] if e["type"] == "error"]
        assert error_events, "终态失败必须追加 error 事件"
        assert error_events[-1]["data"]["code"] == "RANGE_TOO_LARGE"


class TestEventsAndCancel:
    def test_append_event_guarded_by_owner_and_generation(self, repo):
        repo.submit(**submit_args())
        job = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        ok = repo.append_event("t-1", owner="w1", generation=job["generation"],
                               event={"type": "status", "seq": 1, "at_ms": 0, "data": {}},
                               stream_text="abc")
        assert ok
        doc = repo.get("t-1")
        assert doc["events"][0]["type"] == "status"
        assert doc["stream_text"] == "abc"
        # 其他 worker/代次写不进去
        ok2 = repo.append_event("t-1", owner="w9", generation=job["generation"],
                                event={"type": "status", "seq": 2, "at_ms": 0, "data": {}},
                                stream_text="hijack")
        assert not ok2
        assert repo.get("t-1")["stream_text"] == "abc"

    def test_cancel_pending_and_terminal_protection(self, repo):
        repo.submit(**submit_args())
        cancelled = repo.cancel("t-1")
        assert cancelled["status"] == JobStatus.CANCELLED
        # 终态不可再取消/抢占
        assert repo.cancel("t-1") is None
        assert repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3) is None

    def test_commit_success_ignores_cancelled(self, repo):
        repo.submit(**submit_args())
        job = repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        repo.cancel("t-1")
        committed = repo.commit_success("t-1", owner="w1", generation=job["generation"],
                                        result={"summary": "late"}, usage=None,
                                        model_name="fake")
        assert committed is None  # 已取消：迟到结果不入账
        assert repo.get("t-1")["status"] == JobStatus.CANCELLED


class TestCallbackOutbox:
    def test_enqueue_claim_finish(self, repo):
        repo.enqueue_callback("t-1", payload={"taskId": "t-1"})
        rec = repo.claim_due_callback()
        assert rec is not None
        assert rec["attempts"] == 1
        # 失败 → 回 PENDING 退避
        repo.finish_callback(rec["_id"], ok=False, status_code=500,
                             retry_seconds=0.0, max_retries=5)
        again = repo.claim_due_callback()
        assert again is not None
        # 成功 → DELIVERED
        repo.finish_callback(again["_id"], ok=True, status_code=200,
                             retry_seconds=0.0, max_retries=5)
        assert repo.claim_due_callback() is None

    def test_dead_after_max_retries(self, repo):
        repo.enqueue_callback("t-1", payload={"taskId": "t-1"})
        # max_retries=5：第 5 次投递失败后进入 DEAD，不再重试
        for _ in range(5):
            rec = repo.claim_due_callback()
            assert rec is not None
            repo.finish_callback(rec["_id"], ok=False, status_code=500,
                                 retry_seconds=0.0, max_retries=5)
        assert repo.claim_due_callback() is None
