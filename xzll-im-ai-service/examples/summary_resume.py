"""E2：总结图跨进程检查点恢复——独立启动/恢复入口（真实模型验证用）。

两个阶段各为独立进程（模拟真实崩溃/重启）：
  阶段 A（--phase start）：真实模型执行总结，在第 N 段小结提交后"崩溃"退出
                           （进程以非零码结束，SQLite checkpoint 已落盘）；
  阶段 B（--phase resume）：新进程同库同 thread 恢复——先核验来源指纹
                           （--mutate 模拟撤回/清空后失效，应拒绝恢复），
                           通过则从上次提交点续跑至完成。

真实模型凭据经既有环境配置注入（AI_CHAT_PROVIDER/AI_CHAT_BASE_URL/
AI_CHAT_API_KEY/AI_CHAT_MODEL），本脚本不读取也不回显任何密钥。

用法（工作目录 xzll-im-ai-service/）：
  .venv/bin/python examples/summary_resume.py --phase start  --db /tmp/e2cp.sqlite --thread t1:run-1 --crash-after 1
  .venv/bin/python examples/summary_resume.py --phase resume --db /tmp/e2cp.sqlite --thread t1:run-1
  .venv/bin/python examples/summary_resume.py --phase resume --db /tmp/e2cp.sqlite --thread t1:run-1 --mutate   # 来源失效场景
退出码：start 崩溃=3；resume 成功=0；resume 被拒绝=4；用法错误=2。
"""

from __future__ import annotations

import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from app.adapters.chat import ChatCompletion, ChatMessage, Usage  # noqa: E402
from app.config import Settings  # noqa: E402
from app.adapters.chat import OpenAICompatChatModel  # noqa: E402
from app.flows.base import Deadline  # noqa: E402
from app.flows.summary import FlowContext  # noqa: E402
from app.flows.summary_checkpoint import build_checkpointable_graph, resume_summary  # noqa: E402

# 合成语料：3 个连续讨论段（时间间隔 > 2 小时切段），需要多段总结
CORPUS = [
    {"msgId": "s1", "msgCreateTime": 1000,
     "msgContent": "周六包车去爬山，人均预算300，费用AA", "fromUserId": "u-zhou",
     "fromNickname": "小周"},
    {"msgId": "s2", "msgCreateTime": 2000,
     "msgContent": "我来统计人数，明天中午前接龙", "fromUserId": "u-wang",
     "fromNickname": "小王"},
    {"msgId": "s3", "msgCreateTime": 1000 + 3 * 60 * 60 * 1000,
     "msgContent": "户外保险我统一买，出发前一晚完成", "fromUserId": "u-zhou",
     "fromNickname": "小周"},
    {"msgId": "s4", "msgCreateTime": 1000 + 3 * 60 * 60 * 1000 + 5000,
     "msgContent": "集合时间改成周六早上七点半，别迟到", "fromUserId": "u-wang",
     "fromNickname": "小王"},
    {"msgId": "s5", "msgCreateTime": 1000 + 7 * 60 * 60 * 1000,
     "msgContent": "门票我来讲：网上团购价比现场便宜10元", "fromUserId": "u-li",
     "fromNickname": "小李"},
    {"msgId": "s6", "msgCreateTime": 1000 + 7 * 60 * 60 * 1000 + 6000,
     "msgContent": "雨天备用方案：改周日出或者取消，周五晚上定", "fromUserId": "u-li",
     "fromNickname": "小李"},
]


class CrashAfterModel:
    """阶段 A：第 N 次模型调用后模拟进程崩溃。"""

    def __init__(self, inner, crash_after: int):
        self.inner = inner
        self.crash_after = crash_after
        self.calls = 0

    def name(self):
        return self.inner.name()

    def complete(self, messages, tools=None, stop_check=None):
        self.calls += 1
        if self.calls >= self.crash_after:
            # 异常终止（未捕获异常退出）：SQLite 已提交的 checkpoint 保留，
            # 崩溃节点本身不落盘——等价于真实进程在节点中途被杀的持久化语义
            print(f"[crash] 第 {self.calls} 次模型调用前崩溃"
                  f"（此前已完成 {self.calls - 1} 次调用并提交小结）", flush=True)
            raise RuntimeError("SIMULATED CRASH")
        print(f"[crash] 模型调用 #{self.calls} 完成", flush=True)
        return self.inner.complete(messages, tools=tools, stop_check=stop_check)

    def stream(self, messages, stop_check=None):
        yield from self.inner.stream(messages, stop_check=stop_check)


class MutateJava:
    """--mutate：语料被篡改（s3 撤回），用于验证失效来源阻止恢复。"""

    def __init__(self, mutate: bool):
        self.mutate = mutate

    def fetch_all_within_task(self, *, task_id, limit, hard_cap):
        msgs = list(CORPUS)
        if self.mutate:
            msgs = [m for m in msgs if m["msgId"] != "s3"]
        return msgs, {"message_ids": [m["msgId"] for m in msgs],
                      "text_count": len(msgs), "non_text_count": 0}


class PrintEvents:
    def status(self, s):
        print(f"[event] status={s}", flush=True)

    def text_delta(self, d):
        print(f"[event] delta={d[:60]}", flush=True)
        return True

    def emit(self, name, payload=None):
        print(f"[event] {name}: {json.dumps(payload, ensure_ascii=False)[:200]}",
              flush=True)

    def is_cancelled(self):
        return False


class CountingModel:
    """恢复侧模型调用计数：证明已完成小结被复用（恢复后不再为已提交段调模型）。"""

    def __init__(self, inner):
        self.inner = inner
        self.calls = 0

    def name(self):
        return self.inner.name()

    def complete(self, messages, tools=None, stop_check=None):
        self.calls += 1
        print(f"[resume] 模型调用 #{self.calls}", flush=True)
        return self.inner.complete(messages, tools=tools, stop_check=stop_check)

    def stream(self, messages, stop_check=None):
        yield from self.inner.stream(messages, stop_check=stop_check)


def _checkpoint_digest(db_path: str, thread_id: str) -> dict:
    """读取 checkpoint 状态摘要（小结数/段数/首段预览）——归档前后对比用。"""
    graph = build_checkpointable_graph(db_path)
    config = {"configurable": {"thread_id": thread_id}}
    snapshot = graph.get_state(config)
    values = (snapshot.values if snapshot is not None else None) or {}
    segs = values.get("seg_summaries") or []
    return {"seg_summary_count": len(segs),
            "segment_count": len(values.get("segments") or []),
            "first_summary_head": (segs[0][:80] if segs else None),
            "has_final": bool(values.get("final_text"))}


def _real_model() -> OpenAICompatChatModel:
    settings = Settings()
    if settings.chat_provider != "openai_compat" or not settings.chat_api_key:
        print("[fatal] 需要真实模型环境（AI_CHAT_PROVIDER=openai_compat + AI_CHAT_API_KEY）",
              file=sys.stderr)
        sys.exit(2)
    return OpenAICompatChatModel(base_url=settings.chat_base_url,
                                 api_key=settings.chat_api_key,
                                 model=settings.chat_model)


def _ctx(model, mutate: bool) -> FlowContext:
    return FlowContext(model=model, java=MutateJava(mutate),
                       events=PrintEvents(), deadline=Deadline(180),
                       max_messages=50)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--phase", choices=["start", "resume"], required=True)
    ap.add_argument("--db", required=True)
    ap.add_argument("--thread", required=True)
    ap.add_argument("--crash-after", type=int, default=1)
    ap.add_argument("--mutate", action="store_true")
    args = ap.parse_args()

    task_id, request = "t-e2-resume", {"rangeStartMs": 0, "rangeEndMs": 10 ** 12}
    model = _real_model()

    if args.phase == "start":
        wrapped = CrashAfterModel(model, crash_after=args.crash_after)
        graph = build_checkpointable_graph(args.db)
        try:
            resume_summary(graph, thread_id=args.thread, ctx=_ctx(wrapped, False),
                           task_id=task_id, request=request)
        except RuntimeError as exc:
            print(f"[start] 进程异常终止：{exc}（此前提交的 checkpoint 已保留）",
                  flush=True)
            import json as _json
            print("[start] 崩溃后检查点状态=" +
                  _json.dumps(_checkpoint_digest(args.db, args.thread),
                              ensure_ascii=False), flush=True)
            sys.exit(3)
        print("[start] 意外完成（未崩溃）")
        return

    # resume：新进程、新图实例、真实模型（CountingModel 统计恢复侧调用数）
    before = _checkpoint_digest(args.db, args.thread)
    import json as _json
    print("[resume] 恢复前检查点状态=" + _json.dumps(before, ensure_ascii=False),
          flush=True)
    counted = CountingModel(model)
    graph = build_checkpointable_graph(args.db)
    try:
        state = resume_summary(graph, thread_id=args.thread, ctx=_ctx(counted, args.mutate),
                               task_id=task_id, request=request)
    except RuntimeError as exc:
        print(f"[resume] 拒绝恢复：{exc}", flush=True)
        sys.exit(4)
    print("[resume] 恢复完成：")
    print(f"  段小结数={len(state.get('seg_summaries') or [])} "
          f"段数={len(state.get('segments') or [])} "
          f"merge_degraded={state.get('merge_degraded')}")
    print(f"  恢复侧模型调用数={counted.calls}（复用证明：不包含崩溃前已提交段）")
    print(f"  first_summary_head={ (state.get('seg_summaries') or [''])[0][:80] }")
    print(f"  final_text={state.get('final_text', '')[:300]}")


if __name__ == "__main__":
    main()
