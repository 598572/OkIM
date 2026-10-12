"""E2：总结图的 SQLite 检查点恢复（单机教学案例，不扩展为生产多 worker）。

与 app/flows/summary.py 的关系：**节点函数直接复用**（fetch/segment/summarize/
merge/finalize 零逻辑拷贝）；差异只有两点——
1. 运行依赖（model/java/events/deadline 门禁）不进 state：state 仅保留可 JSON
   序列化字段，ctx 经 ``config["configurable"]["ctx"]`` 在每个节点注入；
2. 图接 SqliteSaver，thread_id = "<taskId>:<runId>"（独立任务/重试各有新
   runId；恢复=同 db 同 thread 续跑）。

恢复前核验（来源失效阻止恢复）：resume 前对当前授权来源取指纹（消息 ID+时间
戳集合），与 checkpoint 里保存的 messages 指纹比对；不一致（撤回/清空/权限
变化）→ 拒绝恢复并要求创建新任务，旧 checkpoint 不复用（本轮不做局部重算）。
重复恢复已完成的 thread：langgraph 直接返回终态，不重跑节点、不重复发布。
"""

from __future__ import annotations

import hashlib
import json
import operator
import sqlite3
from typing import Annotated, Any, TypedDict

from langgraph.graph import END, START, StateGraph
from langgraph.checkpoint.sqlite import SqliteSaver

from app.flows.summary import (
    node_empty_result,
    node_fetch,
    node_finalize,
    node_merge,
    node_segment,
    node_summarize_segment,
    route_after_fetch,
    route_after_segment,
)


class ThreadState(TypedDict):
    """检查点 state：全部可 JSON 序列化（运行依赖一律走 config 注入）。"""

    task_id: str
    request: dict[str, Any]
    messages: list[dict[str, Any]]
    registry: dict[str, Any]
    empty_range: bool
    segments: list[list[dict[str, Any]]]
    seg_index: int
    seg_summaries: Annotated[list[str], operator.add]
    final_text: str
    merge_degraded: bool


def _bind(node_fn):
    """把 summary.py 的单参节点适配为 (state, config) 形式：ctx 从 config 注入。"""

    def node(state, config):
        ctx = (config.get("configurable") or {})["ctx"]
        return node_fn({**state, "ctx": ctx})

    node.__name__ = f"bound_{node_fn.__name__}"
    return node


def build_checkpointable_graph(db_path: str):
    """构建接 SQLite 检查点的总结图（每次调用新实例，模拟独立进程）。"""
    conn = sqlite3.connect(db_path, check_same_thread=False)
    saver = SqliteSaver(conn)
    g = StateGraph(ThreadState)
    g.add_node("fetch", _bind(node_fetch))
    g.add_node("empty", _bind(node_empty_result))
    g.add_node("segment", _bind(node_segment))
    g.add_node("summarize_segment", _bind(node_summarize_segment))
    g.add_node("merge", _bind(node_merge))
    g.add_node("finalize", _bind(node_finalize))
    g.add_edge(START, "fetch")
    g.add_conditional_edges("fetch", route_after_fetch,
                            {"segment": "segment", "empty": "empty"})
    g.add_edge("empty", END)
    g.add_edge("segment", "summarize_segment")
    g.add_conditional_edges("summarize_segment", route_after_segment,
                            {"summarize_segment": "summarize_segment",
                             "merge": "merge"})
    g.add_edge("merge", "finalize")
    g.add_edge("finalize", END)
    return g.compile(checkpointer=saver)


def initial_state(task_id: str, request: dict[str, Any]) -> dict[str, Any]:
    return {"task_id": task_id, "request": request, "messages": [],
            "registry": {}, "empty_range": False, "segments": [],
            "seg_index": 0, "seg_summaries": [], "final_text": "",
            "merge_degraded": False}


def _fingerprint_of(messages: list[dict[str, Any]]) -> str:
    payload = json.dumps(
        {"ids": [str(m.get("msgId")) for m in messages],
         "times": [int(m.get("msgCreateTime") or 0) for m in messages]},
        ensure_ascii=False, sort_keys=True)
    return hashlib.sha256(payload.encode()).hexdigest()[:16]


def source_fingerprint(java, *, task_id: str = "t-fp", limit: int = 100,
                       hard_cap: int = 50) -> str:
    """当前授权来源的指纹（重取消息并计算；恢复前核验用）。"""
    messages, _registry = java.fetch_all_within_task(
        task_id=task_id, limit=limit, hard_cap=hard_cap)
    return _fingerprint_of(messages)


def resume_summary(graph, *, thread_id: str, ctx, task_id: str,
                   request: dict[str, Any], recursion_limit: int = 200) -> dict[str, Any]:
    """恢复（或首次启动）一个检查点 thread。

    - 已完成 thread（无待执行节点）：直接返回 checkpoint 终态——不重跑节点、
      不重复发布（幂等恢复）；
    - 有 checkpoint：先核验来源指纹（撤回/清空/权限变化 → 拒绝恢复），
      通过后从上次提交点续跑——已提交小结复用，reducer 不重复追加；
    - 无 checkpoint：等同首次执行。
    """
    config = {"configurable": {"ctx": ctx, "thread_id": thread_id},
              "recursion_limit": recursion_limit}
    snapshot = graph.get_state(config)
    has_checkpoint = bool(snapshot is not None and snapshot.values)
    if has_checkpoint:
        # 来源核验对一切恢复路径生效（含失败中断与已完成短路）——
        # 撤回/清空/权限变化后不得从轨迹副本绕过限制恢复正文
        saved = snapshot.values.get("messages") or []
        if saved:
            now = source_fingerprint(ctx.java, task_id=task_id)
            if _fingerprint_of(saved) != now:
                raise RuntimeError(
                    f"来源已变化（checkpoint 指纹 {_fingerprint_of(saved)} → "
                    f"当前 {now}），拒绝恢复旧状态，请创建新任务")
        if not snapshot.next:
            # 已到 END：返回终态（不重跑节点、不重复发布）
            return dict(snapshot.values)
        # 关键：续跑传 None input——传入初始 state 会把 checkpoint 恢复的字段
        # （messages/segments 等，无 reducer 的整值字段）覆盖回空值
        return graph.invoke(None, config)
    return graph.invoke(initial_state(task_id, request), config)
