"""内部 API 测试：幂等提交、409 冲突、状态查询、取消、SSE 快照与续发、内部密钥。"""

from __future__ import annotations

import json
import time

import pytest
from fastapi.testclient import TestClient

from app.main import create_app


@pytest.fixture
def client(monkeypatch):
    monkeypatch.setenv("AI_MONGO_URI", "mongomock://local")
    monkeypatch.setenv("AI_MONGO_DB", "im_ai_test")
    # SSE 流在测试里必须有限：缩短保活与总时长上限
    monkeypatch.setattr("app.api.internal.EVENT_STREAM_MAX_SECONDS", 0.6)
    monkeypatch.setattr("app.api.internal.SSE_KEEPALIVE_SECONDS", 0.2)
    app = create_app()
    app.state.settings.internal_token = "test-internal-key"
    return TestClient(app)


def _submit_body(task_id="t-1"):
    return {
        "taskId": task_id, "taskType": "SUMMARY", "mode": "PERSONAL",
        "request": {"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100},
    }


HEADERS = {"x-internal-key": "test-internal-key"}


class TestSubmit:
    def test_submit_202_and_idempotent(self, client):
        r1 = client.post("/internal/v1/jobs", json=_submit_body(), headers=HEADERS)
        assert r1.status_code == 202
        assert r1.json()["created"] is True
        r2 = client.post("/internal/v1/jobs", json=_submit_body(), headers=HEADERS)
        assert r2.status_code == 200  # 已有作业按契约返回 200
        assert r2.json()["created"] is False

    def test_conflict_returns_409(self, client):
        client.post("/internal/v1/jobs", json=_submit_body(), headers=HEADERS)
        body = _submit_body()
        body["request"] = {**body["request"], "rangeEndMs": 555}
        r = client.post("/internal/v1/jobs", json=body, headers=HEADERS)
        assert r.status_code == 409

    def test_invalid_range_rejected(self, client):
        body = _submit_body()
        body["request"] = {**body["request"], "rangeStartMs": 100, "rangeEndMs": 100}
        r = client.post("/internal/v1/jobs", json=body, headers=HEADERS)
        assert r.status_code == 400

    def test_unknown_task_type_rejected(self, client):
        body = _submit_body()
        body["taskType"] = "TRANSLATE"
        r = client.post("/internal/v1/jobs", json=body, headers=HEADERS)
        assert r.status_code == 400

    def test_internal_key_required(self, client):
        r = client.post("/internal/v1/jobs", json=_submit_body())
        assert r.status_code == 401


class TestStatusAndCancel:
    def test_status_view(self, client):
        client.post("/internal/v1/jobs", json=_submit_body(), headers=HEADERS)
        r = client.get("/internal/v1/jobs/t-1", headers=HEADERS)
        assert r.status_code == 200
        data = r.json()
        assert data["status"] == "PENDING"
        assert "request" not in data  # 执行视图不带完整请求

    def test_status_404(self, client):
        assert client.get("/internal/v1/jobs/nope", headers=HEADERS).status_code == 404

    def test_cancel(self, client):
        client.post("/internal/v1/jobs", json=_submit_body(), headers=HEADERS)
        r = client.post("/internal/v1/jobs/t-1/cancel", headers=HEADERS)
        assert r.json()["cancelled"] is True
        assert client.get("/internal/v1/jobs/t-1", headers=HEADERS).json()["status"] == "CANCELLED"
        # 终态再取消：不报错，返回未取消
        r2 = client.post("/internal/v1/jobs/t-1/cancel", headers=HEADERS)
        assert r2.json()["cancelled"] is False


class TestEvents:
    def test_snapshot_then_terminal(self, client):
        client.post("/internal/v1/jobs", json=_submit_body(), headers=HEADERS)
        client.post("/internal/v1/jobs/t-1/cancel", headers=HEADERS)
        body = _read_stream(client)
        assert "event: snapshot" in body
        assert "CANCELLED" in body
        # 终态流应结束（只发快照+status，不挂住）

    def test_snapshot_contains_stream_text_after_deltas(self, client):
        client.post("/internal/v1/jobs", json=_submit_body(), headers=HEADERS)
        # 模拟 worker 抢占并写入增量
        repo = client.app.state.repo
        repo.claim_next(worker_id="w1", lease_seconds=30, max_attempts=3)
        repo.append_event("t-1", owner="w1", generation=1,
                          event={"type": "text_delta", "seq": 1, "at_ms": 0,
                                 "data": {"taskId": "t-1", "seq": 1, "delta": "你"}},
                          stream_text="你")
        body = _read_stream(client)
        snap_line = [l for l in body.split("\n") if l.startswith("data:")][0]
        snap = json.loads(snap_line[len("data:"):])
        assert snap["streamText"] == "你"


def _read_stream(client) -> str:
    with client.stream("GET", "/internal/v1/jobs/t-1/events",
                       headers=HEADERS) as resp:
        assert resp.headers["content-type"].startswith("text/event-stream")
        return "".join(chunk for chunk in resp.iter_text())
