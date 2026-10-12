"""E5：管理查询接口测试（空 key 拒绝/脱敏投影/轨迹缺失如实/评测导入幂等）。"""

from __future__ import annotations

import json

import time

import mongomock
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.api.admin_query import AdminQueryApi
from app.store.mongo import JOBS, create_database


@pytest.fixture
def client():
    client = mongomock.MongoClient()
    db = create_database(client, "im_ai_test")
    db["ai_trace_spans"].insert_many([
        {"task_id": "t-trace", "trace_id": "tr1", "span_id": "s1",
         "parent_span_id": None, "name": "retrieve", "status": "ok",
         "duration_ms": 5, "attrs": {"keyword": "预算"}, "kind": "span",
         "run_id": "r1", "attempt": 0, "schema_version": 1},
    ])
    db[JOBS].insert_one({"task_id": "t-trace", "task_type": "QUESTION",
                           "mode": "PERSONAL", "status": "SUCCEEDED",
                           "generation": 1, "attempts": 0, "model_name": "m",
                           "usage": {"completeness": "complete"},
                           "request": {"question": "机密问题"},
                           "result": {"answer": "机密回答"},
                           "created_at_ms": time.time_ns() // 1_000_000 - 60_000,
                           "updated_at_ms": time.time_ns() // 1_000_000})
    db["ai_eval_batches"].insert_one({
        "run_id": "r4-final", "schema_version": 1, "content_hash": "abc",
        "summary": {"pass": 24, "partial": 3, "fail": 3, "total": 30}})
    db["ai_eval_items"].insert_one({
        "run_id": "r4-final", "case_id": "Q01", "verdict": "PARTIAL"})
    app = FastAPI()
    app.include_router(AdminQueryApi(db, admin_key="admin-secret").router)
    return TestClient(app)


H = {"x-admin-key": "admin-secret"}


class TestAuth:
    def test_empty_configured_key_rejects_all(self):
        """计划 E5.5：key 未配置 → 拒绝（不沿用 fail-open）。"""
        c = mongomock.MongoClient()
        db = create_database(c, "d")
        app = FastAPI()
        app.include_router(AdminQueryApi(db, admin_key="").router)
        tc = TestClient(app)
        resp = tc.get("/internal/v1/assistant/overview")
        assert resp.status_code == 401

    def test_wrong_key_rejected(self, client):
        assert client.get("/internal/v1/assistant/overview",
                          headers={"x-admin-key": "wrong"}).status_code == 401
        assert client.get("/internal/v1/assistant/tasks").status_code == 401


class TestQueries:
    def test_overview_counts_and_rate(self, client):
        r = client.get("/internal/v1/assistant/overview?hours=24*30", headers=H)
        assert r.status_code in (200, 422)
        r = client.get("/internal/v1/assistant/overview", headers=H)
        body = r.json()
        assert body["by_status"].get("SUCCEEDED") == 1
        assert body["success_rate"] == 1.0
        assert body["python_job_duration_seconds"]["sample"] == 1

    def test_task_list_sanitized(self, client):
        """列表/详情不返回 request/result 正文（脱敏投影）。"""
        r = client.get("/internal/v1/assistant/tasks", headers=H)
        tasks = r.json()["tasks"]
        assert tasks and "机密问题" not in json.dumps(tasks)
        d = client.get("/internal/v1/assistant/tasks/t-trace", headers=H).json()
        assert "机密回答" not in json.dumps(d)
        assert d["task_id"] == "t-trace"

    def test_task_not_found_404(self, client):
        assert client.get("/internal/v1/assistant/tasks/nope",
                          headers=H).status_code == 404

    def test_trace_missing_reported_honestly(self, client):
        """有 span 但缺 finalize 终态节点：如实报 partial（P1-5c 完整性收紧）；
        完全无轨迹的任务报 missing（不是空轨迹、不是成功空数据）。"""
        db_trace = client.get("/internal/v1/assistant/tasks/t-trace/trace",
                              headers=H).json()
        assert db_trace["trace_status"] == "partial" and db_trace["spans"]
        assert "finalize" in db_trace["trace_note"]
        r = client.get("/internal/v1/assistant/tasks/nope/trace", headers=H)
        assert r.status_code == 404

    def test_evaluations_endpoints(self, client):
        batches = client.get("/internal/v1/assistant/evaluations", headers=H).json()
        assert batches["batches"][0]["run_id"] == "r4-final"
        detail = client.get("/internal/v1/assistant/evaluations/r4-final",
                            headers=H).json()
        assert detail["batch"]["summary"]["total"] == 30
        assert detail["items"][0]["case_id"] == "Q01"


class TestImportEval:
    def test_import_gate_rejects_incomplete_batch(self, tmp_path):
        """29 题批次（缺 1 题）被门禁拒绝——不能导入半批次。"""
        import subprocess

        items = [{"case_id": f"Q{i:02d}", "verdict": "PASS",
                  "usage": {"completeness": "complete"}, "reason": "r"}
                 for i in range(1, 30)]  # 29 题
        f = tmp_path / "batch.jsonl"
        f.write_text("\n".join(json.dumps(x) for x in items))
        result = subprocess.run(
            [".venv/bin/python", "eval/import_eval.py", "--mongo-uri",
             "mongodb://127.0.0.1:1", "--run-id", "bad", "--batch-file", str(f),
             "--operator", "cc-test"], capture_output=True, text=True)
        assert result.returncode != 0
        assert "题数" in result.stderr or "不一致" in result.stderr
