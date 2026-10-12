"""Java 取数客户端：Python 不直连 IM 存储缚，只经 Java 内部接口读取授权原文（开发方案 §5.2）。

鉴权：`x-internal-key`（ch9 内部密钥）+ `x-ai-service-token`（AI 服务专用密钥，
网关不注入，用于区分"AI 服务直连"与"用户经网关"两条通路）。
取数请求必须绑定 taskId，会话与范围由 Java 从任务恢复，本客户端不提供自选会话的入口。
"""

from __future__ import annotations

from typing import Any

import httpx

from app.flows.base import FlowError


class JavaClient:
    def __init__(self, *, base_url: str, internal_key: str, service_token: str,
                 timeout_seconds: float = 30.0) -> None:
        self.base_url = base_url.rstrip("/")
        self._client = httpx.Client(
            timeout=timeout_seconds,
            headers={
                "x-internal-key": internal_key,
                "x-ai-service-token": service_token,
                "Content-Type": "application/json",
            },
        )

    def _check(self, resp: httpx.Response, action: str) -> dict[str, Any]:
        if resp.status_code != 200:
            raise FlowError("INTERNAL_ERROR",
                            f"Java 取数失败({action}): HTTP {resp.status_code}", retryable=True)
        body = resp.json()
        if body.get("code") != 1:
            raise FlowError("AUTHORIZATION_REVOKED",
                            f"Java 拒绝取数({action}): {body.get('msg')}", retryable=False)
        return body.get("data") or {}

    def fetch_messages_page(self, *, task_id: str, cursor_ms: int | None,
                            cursor_msg_id: str | None, limit: int) -> dict[str, Any]:
        """按任务边界分页读取：返回 {messages, hasMore}，升序（旧→新）。

        cursor 语义与 Java 历史查询一致：msgCreateTime+msgId 复合游标，向新翻页。
        """
        resp = self._client.post(
            f"{self.base_url}/api/assistant/internal/messages/query",
            json={"taskId": task_id, "cursorTimeMs": cursor_ms, "cursorMsgId": cursor_msg_id,
                  "limit": limit},
        )
        return self._check(resp, "messages/query")

    def fetch_all_within_task(self, *, task_id: str, limit: int, hard_cap: int,
                              ) -> tuple[list[dict[str, Any]], dict[str, Any]]:
        """读取任务授权范围内的全部可见文本（稳定分页，直至 hasMore=False）。

        hard_cap 用于超长范围保护：达到即抛 RANGE_TOO_LARGE，绝不静默截断。
        返回 (文本消息列表, 输入登记)。
        """
        from app.flows.base import FlowError

        messages: list[dict[str, Any]] = []
        non_text_count = 0
        cursor_ms: int | None = None
        cursor_msg_id: str | None = None
        while True:
            page = self.fetch_messages_page(
                task_id=task_id, cursor_ms=cursor_ms, cursor_msg_id=cursor_msg_id, limit=limit
            )
            batch = page.get("messages") or []
            for m in batch:
                if int(m.get("msgFormat") or 0) == 1:  # MsgFormatEnum.TEXT_MSG
                    messages.append(m)
                else:
                    non_text_count += 1
            if len(messages) > hard_cap:
                raise FlowError("RANGE_TOO_LARGE",
                                f"范围内消息超过上限 {hard_cap}，请缩小时间范围后重试",
                                retryable=False)
            if not page.get("hasMore"):
                break
            if not batch:
                # hasMore=true 但空页：取数状态异常，报错重试而不是静默截断
                raise FlowError("INTERNAL_ERROR", "分页返回空页但声明还有更多数据",
                                retryable=True)
            last = batch[-1]
            cursor_ms = int(last["msgCreateTime"])
            cursor_msg_id = str(last["msgId"])
        registry = {
            "message_ids": [str(m["msgId"]) for m in messages],
            "text_count": len(messages),
            "non_text_count": non_text_count,
        }
        return messages, registry

    # ------------------------------------------------------------ B 批：检索与索引取数

    def recent_moments(self, *, task_id: str) -> dict[str, Any]:
        """我的朋友圈帖子（get_my_moments 工具用；只读、仅本人）。"""
        resp = self._client.post(
            f"{self.base_url}/api/assistant/internal/profile/recent-moments",
            json={"taskId": task_id},
        )
        return self._check(resp, "profile/recent-moments")

    def recent_contacts(self, *, task_id: str) -> dict[str, Any]:
        """最近联系人（按最近私聊消息时间倒序，含昵称；get_recent_contacts 工具用）。"""
        resp = self._client.post(
            f"{self.base_url}/api/assistant/internal/profile/recent-contacts",
            json={"taskId": task_id},
        )
        return self._check(resp, "profile/recent-contacts")

    def profile_stats(self, *, task_id: str) -> dict[str, Any]:
        """本人社交概览（好友数/所在群及成员数；get_my_stats 工具用）。

        身份由 Java 从任务归属恢复——不接受任何 userId 参数（只读、仅本人）。
        """
        resp = self._client.post(
            f"{self.base_url}/api/assistant/internal/profile/stats",
            json={"taskId": task_id},
        )
        return self._check(resp, "profile/stats")

    def keyword_search(self, *, task_id: str, keyword: str, limit: int = 10) -> list[dict[str, Any]]:
        resp = self._client.post(
            f"{self.base_url}/api/assistant/internal/search",
            json={"taskId": task_id, "keyword": keyword, "limit": limit},
        )
        return self._check(resp, "search").get("messages") or []

    def read_messages_batch(self, *, task_id: str, msg_ids: list[str]) -> list[dict[str, Any]]:
        resp = self._client.post(
            f"{self.base_url}/api/assistant/internal/messages/batch-get",
            json={"taskId": task_id, "msgIds": msg_ids},
        )
        return self._check(resp, "messages/batch-get").get("messages") or []

    def read_message_context(self, *, task_id: str, msg_id: str,
                             before: int = 2, after: int = 2) -> dict[str, Any]:
        resp = self._client.post(
            f"{self.base_url}/api/assistant/internal/messages/context",
            json={"taskId": task_id, "msgId": msg_id, "before": before, "after": after},
        )
        return self._check(resp, "messages/context")

    def fetch_index_page(self, *, index_job_id: str, cursor_time_ms: int | None = None,
                         cursor_msg_id: str | None = None, limit: int = 100) -> dict[str, Any]:
        resp = self._client.post(
            f"{self.base_url}/api/assistant/internal/index/fetch",
            json={"indexJobId": int(index_job_id), "cursorTimeMs": cursor_time_ms,
                  "cursorMsgId": cursor_msg_id, "limit": limit},
        )
        return self._check(resp, "index/fetch")

    def report_index_progress(self, *, index_job_id: str, status: str,
                              watermark_time_ms: int | None = None,
                              watermark_msg_id: str | None = None,
                              indexed_count: int | None = None, error: str | None = None) -> None:
        resp = self._client.post(
            f"{self.base_url}/api/assistant/internal/index/progress",
            json={"indexJobId": int(index_job_id), "status": status,
                  "watermarkTimeMs": watermark_time_ms, "watermarkMsgId": watermark_msg_id,
                  "indexedCount": indexed_count, "error": error},
        )
        self._check(resp, "index/progress")
