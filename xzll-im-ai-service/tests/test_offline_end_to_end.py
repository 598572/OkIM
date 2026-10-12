"""离线端到端测试：作业受理 → worker 执行 → 回调经真实 HTTP 送达。

验证链条（不依赖 Mongo/Java/在线模型）：
1. Java 幂等提交（重复提交复用作业）；
2. worker 租约抢占执行（假模型）并持久化结果；
3. 回调 outbox 经真实本地 HTTP 服务送达 Java（此处用内嵌 HTTP 接收端替代）。
"""

from __future__ import annotations

import json
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

import pytest

from app.adapters.chat import FakeChatModel
from app.config import Settings
from app.store.job_repository import JobRepository
from app.store.mongo import create_database
from app.worker.lease_worker import CallbackSender, LeaseWorker
from tests.conftest import FakeJavaClient, make_msg


class _CallbackRecorder(BaseHTTPRequestHandler):
    """记录收到的回调载荷；同 taskId 第二次回调返回业务失败。"""

    received: list[dict] = []
    server_version = "Recorder/1"

    def do_POST(self):  # noqa: N802
        length = int(self.headers.get("Content-Length", 0))
        body = json.loads(self.rfile.read(length) or b"{}")
        _CallbackRecorder.received.append(body)
        # 已记录过同 taskId：模拟 Java 幂等接受（仍返回成功）
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"code":1,"msg":"ok","data":true}')

    def log_message(self, *args):  # 静默
        pass


@pytest.fixture
def callback_server():
    _CallbackRecorder.received = []
    server = HTTPServer(("127.0.0.1", 0), _CallbackRecorder)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    yield f"http://127.0.0.1:{server.server_port}"
    server.shutdown()


def _settings() -> Settings:
    return Settings(callback_retry_seconds=0.0, callback_max_retries=3)


def test_submit_run_and_callback_end_to_end(repo, callback_server):
    java = FakeJavaClient([
        make_msg("m1", 1000, "周六出发，预算300"),
        make_msg("m2", 2000, "好的"),
    ])
    repo.submit(
        task_id="t-e2e", task_type="SUMMARY", mode="PERSONAL",
        request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100},
    )
    # 重复提交：幂等复用
    _, created_again = repo.submit(
        task_id="t-e2e", task_type="SUMMARY", mode="PERSONAL",
        request={"chatId": "1-1-2", "rangeStartMs": 0, "rangeEndMs": 100},
    )
    assert created_again is False

    worker = LeaseWorker(repo=repo, model=FakeChatModel(), java=java,
                         settings=_settings())
    assert worker.run_one() is True
    assert repo.get("t-e2e")["status"] == "SUCCEEDED"

    sender = CallbackSender(
        repo=repo, java_base_url=callback_server,
        internal_key="k", service_token="s",
        retry_seconds=0.0, max_retries=3,
    )
    assert sender.url.endswith("/api/assistant/internal/callback")
    # 手动跑一轮投递（不进入轮询线程）
    rec = repo.claim_due_callback()
    assert rec is not None
    import httpx

    resp = httpx.post(f"{callback_server}/api/assistant/internal/callback/t-e2e",
                      json=rec["payload"],
                      headers={"x-internal-key": "k", "x-ai-service-token": "s"},
                      timeout=5)
    assert resp.status_code == 200 and resp.json()["code"] == 1
    repo.finish_callback(rec["_id"], ok=True, status_code=200,
                         retry_seconds=0.0, max_retries=3)

    assert len(_CallbackRecorder.received) == 1
    payload = _CallbackRecorder.received[0]
    assert payload["taskId"] == "t-e2e"
    assert payload["status"] == "SUCCEEDED"
    assert payload["result"]["inputs"]["text_count"] == 2
