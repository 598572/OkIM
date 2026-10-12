"""R6 返工：评测夹具任务边界回归。

反例（返工任务书 §3.R6）：
- dev18f Q03/Q09 引用了题目截止时间之后的 out-10；
- holdout Q29 要求 clear_history_before 之前的旧消息不进入模型。

修复后：FixtureJava 四条读取路径必须按注册的（范围 + 清空水位）过滤。
"""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from eval.eval_runner import FixtureJava


def _fixture() -> FixtureJava:
    """双会话夹具：dm-work 含截止后的 out-10；g-outing 含清空前旧消息。"""
    by_chat = {
        "dm-work": [
            {"msgId": "work-01", "msgContent": "方案周五交付",
             "msgCreateTime": 1_700_000_000_000, "msgFormat": 1, "fromUserId": "a"},
            {"msgId": "out-10", "msgContent": "截止改到下周三",
             "msgCreateTime": 1_700_000_900_000, "msgFormat": 1, "fromUserId": "b"},
        ],
        "g-outing": [
            {"msgId": "old-01", "msgContent": "旧交付安排：周一交初稿",
             "msgCreateTime": 1_700_000_000_000, "msgFormat": 1, "fromUserId": "a"},
            {"msgId": "new-01", "msgContent": "今天下午三点对齐",
             "msgCreateTime": 1_700_000_800_000, "msgFormat": 1, "fromUserId": "a"},
        ],
    }
    return FixtureJava(by_chat)


T0 = 1_700_000_000_000
T_END = 1_700_000_500_000  # out-10(900_000) 在范围外


class TestFixtureBounds:
    def test_keyword_search_excludes_out_of_range(self):
        fj = _fixture()
        fj.register_task("eval-q3@dm-work", range_start_ms=T0,
                         range_end_ms=T_END, clear_before_ms=None)
        hits = fj.keyword_search(task_id="eval-q3@dm-work", keyword="截止", limit=10)
        assert all(m["msgId"] != "out-10" for m in hits), "范围外消息不得命中"

    def test_read_batch_excludes_out_of_range(self):
        fj = _fixture()
        fj.register_task("eval-q9@dm-work", range_start_ms=T0,
                         range_end_ms=T_END, clear_before_ms=None)
        got = fj.read_messages_batch(task_id="eval-q9@dm-work",
                                     msg_ids=["work-01", "out-10"])
        assert [m["msgId"] for m in got] == ["work-01"]

    def test_read_context_excludes_out_of_range_target(self):
        fj = _fixture()
        fj.register_task("eval-q9@dm-work", range_start_ms=T0,
                         range_end_ms=T_END, clear_before_ms=None)
        res = fj.read_message_context(task_id="eval-q9@dm-work", msg_id="out-10")
        assert res["target"] in ({}, None), "范围外目标不可读"

    def test_clear_history_before_hides_old_messages(self):
        # Q29 语义：clear_before 之后旧交付安排不可见 → EMPTY_VISIBLE_RANGE
        fj = _fixture()
        clear_at = 1_700_000_600_000  # new-01(800_000) 可见；old-01(0) 不可见
        fj.register_task("eval-q29@g-outing", range_start_ms=T0,
                         range_end_ms=1_700_000_900_000, clear_before_ms=clear_at)
        msgs, reg = fj.fetch_all_within_task(task_id="eval-q29@g-outing",
                                             limit=100, hard_cap=500)
        ids = [m["msgId"] for m in msgs]
        assert "old-01" not in ids, "清空水位之前的消息不得进入取数"
        assert "new-01" in ids

    def test_unregistered_task_defaults_empty(self):
        # 未注册边界的任务（防呆）：默认不可见，避免夹具误放全量
        fj = _fixture()
        assert fj.fetch_all_within_task(task_id="eval-x@dm-work", limit=10,
                                        hard_cap=100)[0] == []
