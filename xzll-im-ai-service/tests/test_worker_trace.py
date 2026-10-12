"""E3：worker 级轨迹——每次执行尝试落 JSONL（含失败路径），按任务可整理。"""

from __future__ import annotations

import json

from app.adapters.chat import FakeChatModel
from app.observability.trace import build_report
from app.worker.lease_worker import LeaseWorker
from tests.conftest import FakeJavaClient, make_msg
from tests.test_offline_end_to_end import _settings


class _Store:
    def search(self, **kw):
        return []


class _Embedding:
    def embed(self, texts):
        return [[0.0]]


class _Java:
    """具备 qa 流程所需接口的假 Java（原文固定，不承载内容断言）。"""

    def keyword_search(self, task_id, keyword, limit):
        return [{"msgId": "7001", "msgContent": "活动预算人均120元",
                 "msgCreateTime": 1000}]

    def read_messages_batch(self, task_id, msg_ids):
        return [{"msgId": "7001", "msgContent": "活动预算人均120元",
                 "msgCreateTime": 1000, "fromUserId": "u-zhou"}]


def test_worker_success_run_writes_trace(tmp_path, monkeypatch, repo):
    monkeypatch.setenv("AI_TRACE_DIR", str(tmp_path))
    repo.submit(task_id="t-trace-1", task_type="QUESTION", mode="PERSONAL",
                request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100,
                         "actorId": "u-li", "grantId": "g-1",
                         "question": "预算多少"})
    worker = LeaseWorker(repo=repo, model=FakeChatModel(), java=_Java(),
                         settings=_settings(), qa_store=_Store(),
                         qa_embedding=_Embedding())
    worker.run_one()
    assert repo.get("t-trace-1")["status"] == "SUCCEEDED"
    files = list(tmp_path.glob("task-t-trace-1-run-*.jsonl"))
    assert files, "成功执行须落轨迹 JSONL"
    report = build_report(files)
    run = report["t-trace-1"][0]
    assert run["integrity"] == "complete"
    spans = [json.loads(l) for l in files[0].read_text().splitlines()]
    names = [s.get("name") for s in spans]
    assert "retrieve" in names and "context_assembly" in names


def test_worker_failure_run_writes_error_trace(tmp_path, monkeypatch, repo):
    monkeypatch.setenv("AI_TRACE_DIR", str(tmp_path))
    repo.submit(task_id="t-trace-2", task_type="QUESTION", mode="PERSONAL",
                request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100,
                         "actorId": "u-li", "grantId": "g-1",
                         "question": "预算多少"})
    # 无检索组件 → INTERNAL_ERROR（失败轨迹必须留痕）
    worker = LeaseWorker(repo=repo, model=FakeChatModel(),
                         java=FakeJavaClient([]), settings=_settings(),
                         qa_store=None, qa_embedding=None)
    worker.run_one()
    assert repo.get("t-trace-2")["status"] == "FAILED"
    files = list(tmp_path.glob("task-t-trace-2-run-*.jsonl"))
    assert files, "失败执行同样须落轨迹"
    events = [json.loads(l) for l in files[0].read_text().splitlines()]
    assert any(e.get("name") == "finalize" and e["attrs"]["status"].startswith("error")
               for e in events), "失败轨迹须含 finalize(error)"
