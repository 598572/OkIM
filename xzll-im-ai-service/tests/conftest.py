"""测试公共夹具：mongomock 内存库 + 假模型 + 假 Java 客户端。"""

from __future__ import annotations

import mongomock
import pytest

from app.adapters.chat import FakeChatModel, UsageTrackingChatModel
from app.store.job_repository import JobRepository
from app.store.mongo import create_database


class FakeJavaClient:
    """替代 JavaClient：返回教学语料的形状（msgFormat=1 为文本）。"""

    def __init__(self, messages: list[dict] | None = None, *, page_size: int = 3):
        self.messages = messages or []
        self.page_size = page_size
        self.calls: list[dict] = []

    def fetch_messages_page(self, *, task_id, cursor_ms, cursor_msg_id, limit):
        self.calls.append({"cursor_ms": cursor_ms, "cursor_msg_id": cursor_msg_id})
        msgs = sorted(self.messages, key=lambda m: (m["msgCreateTime"], m["msgId"]))
        if cursor_ms is None:
            batch = msgs[:limit]
        else:
            batch = [m for m in msgs if (m["msgCreateTime"], m["msgId"]) >
                     (cursor_ms, cursor_msg_id)][:limit]
        has_more = len([m for m in msgs if cursor_ms is None or
                        (m["msgCreateTime"], m["msgId"]) > (cursor_ms, cursor_msg_id)]) > len(batch)
        return {"messages": batch, "hasMore": has_more and len(batch) > 0}

    def fetch_all_within_task(self, *, task_id, limit, hard_cap):
        from app.flows.base import FlowError

        msgs = [m for m in sorted(self.messages, key=lambda m: (m["msgCreateTime"], m["msgId"]))
                if int(m.get("msgFormat") or 0) == 1]
        non_text = len([m for m in self.messages if int(m.get("msgFormat") or 0) != 1])
        if len(msgs) > hard_cap:
            raise FlowError("RANGE_TOO_LARGE", "over cap", retryable=False)
        registry = {"message_ids": [str(m["msgId"]) for m in msgs],
                    "text_count": len(msgs), "non_text_count": non_text}
        return msgs, registry


@pytest.fixture
def repo():
    client = mongomock.MongoClient()
    return JobRepository(create_database(client, "im_ai_test"))


@pytest.fixture
def fake_model():
    return UsageTrackingChatModel(inner=FakeChatModel())


@pytest.fixture
def fake_java():
    return FakeJavaClient()


def make_msg(msg_id: str, ts_ms: int, content: str, *, sender: str = "u1",
             fmt: int = 1) -> dict:
    return {"msgId": msg_id, "msgContent": content, "msgCreateTime": ts_ms,
            "msgFormat": fmt, "fromUserId": sender, "fromNickname": f"昵称{sender}"}
