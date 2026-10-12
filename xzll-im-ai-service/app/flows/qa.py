"""历史问答流程（B 批；R5 返工：原生 Function Calling 受控工具循环）。

链路：向量候选（Qdrant，授权过滤）+ 关键词候选（Java）→ RRF 融合（常数 60）→
Java 读候选原文（服务端复核授权）→ 组织上下文 → 模型生成 → 引用核对。

工具与预算（R5：原生工具协议，替代 v1.1 的"模型输出文本 JSON+正则解析"）：
- 只暴露 search_messages / read_message_context / get_my_stats 只读工具；
- 最多三轮工具往返、每轮最多两个工具调用，服务端限制候选数量与范围；
- 工具执行绑定服务端任务上下文（统一边界），模型参数不决定身份与范围；
- 超过预算/取消/超时/租约失效即停止；答案引用必须来自本次获准的来源集合。
"""

from __future__ import annotations

import json
import re
from typing import Any

from app.adapters.chat import (ChatMessage, ToolCallRequest, ToolDef,
                               stream_with_tools_via_complete)
from app.flows.base import Deadline, EventEmitter, FlowError, build_stop_check
from app.flows.citation_hygiene import MSG_TAG, strip_unmapped_citations
from app.flows.indexing import rrf_merge

PROMPT_VERSION = "qa-v2.0"  # v2.0：原生 Function Calling（替代 v1.1 文本 JSON 工具语法）
VECTOR_CANDIDATES = 30  # round-5：10→30（生产级召回；旧相似 chunk 多，top-10 挤占新消息）
KEYWORD_CANDIDATES = 10
MAX_TOOL_ROUNDS = 3
MAX_TOOL_CALLS_PER_ROUND = 2
CONTEXT_CHAR_BUDGET = 12000
MSG_PATTERN = re.compile(r"\[msg:([^\]\s]+)\]")

# R5：原生工具定义（JSON Schema 参数；描述面向检索卫生）
TOOLS: list[ToolDef] = [
    ToolDef(
        name="search_messages",
        description="在当前会话的任务范围内按关键词检索消息原文。关键词用 1~4 个字的短词（如\"包车\"\"统计\"），不要用整句。",
        parameters={
            "type": "object",
            "properties": {
                "keyword": {"type": "string", "description": "检索关键词（短词）"},
            },
            "required": ["keyword"],
        },
    ),
    ToolDef(
        name="get_my_stats",
        description="查询用户本人的社交概览：好友数量、所在的群（群名与成员数）。"
                    "当用户问\"我有几个好友\"\"我在哪些群\"等自身信息时调用；只读、仅本人数据。",
        parameters={"type": "object", "properties": {}, "required": []},
    ),
    ToolDef(
        name="get_recent_contacts",
        description="查询用户最近的私聊联系人（按最近消息时间排序，含昵称）。"
                    "当用户问\"最近和谁聊天\"\"最近联系人\"等时调用；只读、仅本人数据。",
        parameters={"type": "object", "properties": {}, "required": []},
    ),
    ToolDef(
        name="get_my_moments",
        description="查询用户本人发布的朋友圈帖子（内容摘要/点赞数/评论数/图片数，按时间倒序）。"
                    "当用户问\"我发过哪些朋友圈\"\"我的朋友圈\"等时调用；只读、仅本人数据。",
        parameters={"type": "object", "properties": {}, "required": []},
    ),
    ToolDef(
        name="read_message_context",
        description="读取某条消息（按 msgId）及其前后相邻消息，用于澄清上下文。",
        parameters={
            "type": "object",
            "properties": {
                "msgId": {"type": "string", "description": "目标消息 ID"},
                "before": {"type": "integer", "description": "往前取几条（0~10，默认 3）"},
                "after": {"type": "integer", "description": "往后取几条（0~10，默认 3）"},
            },
            "required": ["msgId"],
        },
    ),
]

def personal_tools() -> list[str]:
    """个人数据工具名集合（群公开任务不得声明——私人数据不得公开到群）。"""
    return ["get_my_stats", "get_recent_contacts", "get_my_moments"]


SYSTEM_PROMPT = (
    "你是IM消息问答助手。只依据工具返回的消息原文回答，不添加没有依据的内容。\n"
    "需要补充依据时调用工具；不需要时直接回答。\n"
    "用户询问自身信息（好友数量、所在的群、最近联系人、我发的朋友圈等）时调用 get_my_stats / get_recent_contacts / get_my_moments 查询真实数据，只依据返回结果回答。\n"
    "排版要求：回答用 Markdown 组织——小节标题用 **加粗** 独立成行；多条信息用序号列表；多条目对比（如群列表、时间地点对照）用 Markdown 表格（表头 | 列名 | 形式）。标题与结构让内容醒目易读。\n"
    "如果上面给到的候选消息不足以回答，必须调用 search_messages 用 1~4 字短词（取自问题关键词）补查，不要直接回答\"资料不足\"。\n"
    "回答中引用依据时在对应句子末尾标注来源消息ID，格式 [msg:ID]。\n"
    "确实没有依据时，直接回答\"资料不足\"并说明缺什么。不要把工具调用语法写进回答。"
)


class QaContext:
    def __init__(self, *, model, java, store, embedding, events: EventEmitter,
                 deadline: Deadline, task_id: str, grant_id: str = "",
                 grant_ids: list[str] | None = None, reranker=None,
                 renew_lease=None, renew_interval_seconds: float = 10.0,
                 stop=None, tracer=None, display_tz_offset_hours: int = 8) -> None:
        self.model = model
        self.stop = stop  # ExecutionGate（F05）：worker 注入，取消/超时/租约共用
        self.java = java
        self.store = store
        self.embedding = embedding
        self.events = events
        self.deadline = deadline
        self.task_id = task_id
        self.grant_id = grant_id
        # M3 scope=ALL：多 grant 聚合检索（单会话任务退化为单元素列表）
        self.grant_ids = [str(g) for g in (grant_ids or []) if str(g)] or (
            [grant_id] if grant_id else [])
        # E1 重排接入主链（可开关）：None=关闭（直通基线，不加载任何模型权重）
        self.reranker = reranker
        # 安全（独立复核 2026-10-08）：群公开任务标记——个人数据工具分发时拒绝
        self.group_public = False
        self.source_ids: set[str] = set()
        self.tool_rounds = 0
        self.tracer = tracer  # E3：可选过程追踪（脱敏轨迹）
        self.display_tz_offset_hours = display_tz_offset_hours  # E-UX 日期展示时区
        self._renew = renew_lease
        self.renew_interval_seconds = renew_interval_seconds
        self._last_renew = 0.0

    def renew_lease(self, force: bool = False) -> None:
        import time

        if self._renew is None:
            return
        now = time.monotonic()
        if not force and now - self._last_renew < self.renew_interval_seconds:
            return  # 节流；关键检查点用 force=True 绕过
        self._last_renew = now
        if not self._renew():
            raise FlowError("LEASE_LOST", "租约已被其他执行器接管，本代次停止", retryable=False)


def _render(msg: dict[str, Any]) -> str:
    nickname = msg.get("fromNickname") or msg.get("fromUserId") or "?"
    content = (msg.get("msgContent") or "").replace("\n", " ")
    return f"[msg:{msg['msgId']}] {nickname}: {content}"


def _json_error_of(result_json: str) -> str | None:
    """工具结果里的结构化错误（如"未执行"）——E3 只留错误摘要，不留正文。"""
    try:
        payload = json.loads(result_json)
    except Exception:
        return None
    err = payload.get("error") if isinstance(payload, dict) else None
    return str(err)[:120] if err else None


def _question_terms(question: str) -> list[str]:
    """中文问句的关键词通道切分（round-5 召回修复）。

    中文无空格分词：整句作为 regex 子串几乎必空转（如「保险名单什么时候要」）。
    按标点/疑问词切出子句，再从子句中截取 2~6 字的语义片段（名词短语近似），
    多路检索合并去重。保守上限 4 路，防长问题打爆取数接口。
    """
    import re as _re
    clauses = [c for c in _re.split(r"[，。？?！!、；;：:\s]+", question) if c]
    terms: list[str] = []
    for clause in clauses:
        for t in (clause, clause[:6], clause[:4], clause[:2]):
            t = t.strip()
            if len(t) >= 2 and t not in terms:
                terms.append(t)
                break  # 每个子句取最长可用片段即可
        if len(terms) >= 4:
            break
    return terms or ([question.strip()] if question.strip() else [])


def retrieve_candidates(ctx: QaContext, question: str) -> tuple[list[dict[str, Any]], list[str]]:
    """向量 + 关键词双路候选，RRF 融合。返回 (候选原文, 融合后的来源ID列表)。

    P1-5a：span 包住检索操作本体（此前包的是事后属性登记，耗时恒 0~1ms）。"""
    tracer = getattr(ctx, "tracer", None)
    _sp = tracer.span("retrieve", keyword=question) if tracer is not None else None
    vector_ids: list[str] = []
    chunk_texts: dict[str, str] = {}
    vector_degraded: str | None = None
    try:
        vector = ctx.embedding.embed([question])[0]
        for hit in ctx.store.search(vector=vector, grant_ids=ctx.grant_ids,
                                    top_k=VECTOR_CANDIDATES):
            for mid in hit.get("msg_ids", []) or []:
                if mid not in vector_ids:
                    vector_ids.append(mid)
                    chunk_texts[mid] = hit.get("text", "")
    except Exception as exc:  # 向量通道失败不阻断：关键词通道仍可用
        vector_degraded = type(exc).__name__
        ctx.events.status(f"VECTOR_SEARCH_DEGRADED:{vector_degraded}")
        if _sp is not None:
            _sp.record["attrs"]["vector_degraded"] = vector_degraded

    keyword_ids: list[str] = []
    # round-5 召回修复：中文问句按子句多路检索（整句 regex 子串几乎必空转）；
    # 命中按「消息命中的路数」加权——被越多子句命中的消息排越前（RRF 之前的事件级权重）。
    term_hits: dict[str, int] = {}
    for term in _question_terms(question):
        try:
            hits = ctx.java.keyword_search(task_id=ctx.task_id, keyword=term,
                                           limit=KEYWORD_CANDIDATES)
        except Exception:  # 单路失败不拖垮其他子句
            continue
        for m in hits:
            mid = str(m["msgId"])
            term_hits[mid] = term_hits.get(mid, 0) + 1
            if mid not in keyword_ids:
                keyword_ids.append(mid)
    # 命中路数多的消息靠前（同路数内保持首次命中序）
    keyword_ids.sort(key=lambda mid: -term_hits.get(mid, 0))

    fused = rrf_merge(vector_ids, keyword_ids, top_n=VECTOR_CANDIDATES + KEYWORD_CANDIDATES)
    if not fused:
        if _sp is not None:
            _sp.attr("vector_ids", len(vector_ids))
            _sp.attr("keyword_ids", len(keyword_ids))
            _sp.attr("fused", 0)
            _sp.close()
        return [], []
    originals = ctx.java.read_messages_batch(task_id=ctx.task_id, msg_ids=fused)
    by_id = {str(m["msgId"]): m for m in originals}
    # 只保留服务端复核后仍可见的候选（越权/撤回 ID 在此被剔除）
    ordered = [by_id[mid] for mid in fused if mid in by_id]
    if _sp is not None:
        # E3：双路数量、融合数、授权回源存活数与淘汰数（只记 ID 数量，不记正文）
        _sp.attr("vector_ids", len(vector_ids))
        _sp.attr("keyword_ids", len(keyword_ids))
        _sp.attr("fused", len(fused))
        _sp.attr("authorized_alive", len(ordered))
        _sp.attr("dropped_by_authorization", len(fused) - len(ordered))
        _sp.close()
    # E1 重排接入主链（可开关；失败/degraded 如实回退原序，不计作重排成功）。
    # 只对获准候选重排，不得补入候选之外的消息。
    reranker = getattr(ctx, "reranker", None)
    if reranker is not None and ordered:
        try:
            result = reranker.rank(question, ordered, stop_check=ctx.stop)
            ordered = result.candidates
            if tracer is not None:
                with tracer.span("rerank", model=result.model or "null",
                                 skipped=result.skipped) as sp:
                    sp.attr("in_len", len(result.candidates))
                    sp.attr("degraded", result.degraded)
                    sp.attr("reason", result.reason)
        except Exception as exc:  # 重排故障如实回退原序
            if tracer is not None:
                with tracer.span("rerank", model="?", skipped=False) as sp:
                    sp.record["status"] = "error"
                    sp.attr("error", f"{type(exc).__name__}: {exc}")
            ctx.events.status("RERANK_DEGRADED")
    return ordered, [str(m["msgId"]) for m in ordered]


def build_context_block(candidates: list[dict[str, Any]]) -> str:
    lines = [_render(m) for m in candidates]
    block = "\n".join(lines)
    if len(block) > CONTEXT_CHAR_BUDGET:
        block = block[:CONTEXT_CHAR_BUDGET]
    return block


def _dispatch_tool(ctx: QaContext, call: ToolCallRequest) -> str:
    """授权分发（R5）：任务/用户身份来自服务端上下文，模型参数不影响范围。

    返回工具结果 JSON 字符串（作为 tool 消息回传）；非法参数/未知工具返回
    结构化错误（模型可下一轮自纠），越界查询由 Java 统一边界兜底。
    """
    import json as _json

    args = call.arguments or {}
    # 安全双保险（独立复核 2026-10-08）：群公开任务的回答会发布到群里，
    # 个人数据工具必须拒绝（模型侧已不声明；此处防伪造 tool_calls 绕过）
    if getattr(ctx, "group_public", False) and call.name in personal_tools():
        return _json.dumps({"error": "个人数据工具不适用于群公开任务"},
                           ensure_ascii=False)
    if call.name == "search_messages":
        keyword = str(args.get("keyword") or "").strip()
        if not keyword or len(keyword) > 50:
            return _json.dumps({"error": "keyword 必须为 1~50 字的短词"},
                               ensure_ascii=False)
        hits = ctx.java.keyword_search(task_id=ctx.task_id, keyword=keyword, limit=5)
        return _json.dumps({"messages": hits}, ensure_ascii=False, default=str)
    if call.name == "get_my_stats":
        # 只读个人概览：无参数；身份由服务端从任务恢复
        return _json.dumps(ctx.java.profile_stats(task_id=ctx.task_id),
                           ensure_ascii=False, default=str)
    if call.name == "get_recent_contacts":
        # 只读最近联系人：无参数；身份由服务端从任务恢复
        return _json.dumps(ctx.java.recent_contacts(task_id=ctx.task_id),
                           ensure_ascii=False, default=str)
    if call.name == "get_my_moments":
        return _json.dumps(ctx.java.recent_moments(task_id=ctx.task_id),
                           ensure_ascii=False, default=str)
    if call.name == "read_message_context":
        msg_id = str(args.get("msgId") or "").strip()
        if not msg_id:
            return _json.dumps({"error": "msgId 必填"}, ensure_ascii=False)
        # F08：严格区分缺省 / 合法零 / 非法——按工具声明（0~10 整数）校验
        def _window(value, field):
            if value is None:
                return 3  # 缺省
            if isinstance(value, bool) or not isinstance(value, int):
                return None  # 非法类型（JSON 里浮点/字符串都拒）
            if value < 0 or value > 10:
                return None  # 越界
            return value  # 合法零保留

        before = _window(args.get("before"), "before")
        after = _window(args.get("after"), "after")
        if before is None or after is None:
            return _json.dumps(
                {"error": "before/after 须为 0~10 的整数（缺省 3）"},
                ensure_ascii=False)
        res = ctx.java.read_message_context(task_id=ctx.task_id, msg_id=msg_id,
                                            before=before, after=after)
        return _json.dumps(res, ensure_ascii=False, default=str)
    return _json.dumps({"error": f"未知工具: {call.name}"}, ensure_ascii=False)


def _filter_result_to_sources(result_json: str, allowed_ids: set[str]) -> str:
    """F07：把工具结果按获准来源集合过滤后再发给模型——模型看到的与最终 sources
    一致（超出预算的结果不进入上下文，也不得用无关来源替代实际依据）。"""
    import json as _json

    try:
        payload = _json.loads(result_json)
    except Exception:
        return result_json

    def _keep(m):
        return str(m.get("msgId")) in allowed_ids

    out = dict(payload)
    if isinstance(payload.get("messages"), list):
        out["messages"] = [m for m in payload["messages"] if _keep(m)]
    if isinstance(payload.get("neighbors"), list):
        out["neighbors"] = [m for m in payload["neighbors"] if _keep(m)]
    if payload.get("target") and not _keep(payload["target"]):
        out["target"] = None
    return _json.dumps(out, ensure_ascii=False, default=str)


def _collect_tool_messages(results: list[str],
                           candidates: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """从已执行的工具结果收集新原文（去重、限量；不重复执行工具）。"""
    import json as _json

    extra: list[dict[str, Any]] = []
    for result_json in results:
        try:
            payload = _json.loads(result_json)
        except Exception:
            continue
        for m in payload.get("messages") or []:
            extra.append(m)
        target = payload.get("target")
        if target:
            extra.append(target)
        neighbors = payload.get("neighbors") or []
        extra.extend(neighbors)
    existing = {str(m["msgId"]) for m in candidates}
    fresh = [m for m in extra if str(m["msgId"]) not in existing]
    return fresh[:10]


def strip_tool_syntax(text: str) -> tuple[str, bool]:
    """输出卫生（qa-v2.0 保留）：预算尽时模型可能在正文残留工具调用语法——
    剥离代码块与裸 JSON，不留调试语法给用户。返回 (净化文本, 是否剥离过)。"""
    cleaned = re.sub(r"```json\s*\{[^{}]*\"tool\"[^{}]*\}\s*```", "", text)
    cleaned = re.sub(r"\{[^{}]*\"tool\"\s*:\s*\"[\w]+\"[^{}]*\}", "", cleaned)
    return cleaned.strip(), cleaned != text


# E-UX：流式句缓冲切分——在句读/换行后切出可安全下发的段
_SENTENCE_END = re.compile(r"[。！？!?\n]")


def _flush_slice(buf: str) -> tuple[str, str]:
    """从句缓冲切出可安全下发的段。返回 (可下发段, 余留缓冲)。

    安全条件：切点在句读之后，且段内不存在未闭合的 "[msg:"（引用 ID 不得
    跨分片——行内人话化替换需要完整标注才能命中）。
    """
    cut = 0
    for m in _SENTENCE_END.finditer(buf):
        cut = m.end()
    if cut == 0:
        return "", buf
    head = buf[:cut]
    idx = head.find("[msg:")
    if idx != -1 and "]" not in head[idx:]:
        return "", buf
    return head, buf[cut:]


def build_inline_citation(by_id: dict[str, dict[str, Any]],
                          tz_offset_hours: int):
    """构造行内引用替换函数（E-UX）：[msg:ID] → （M月D日 昵称）。

    不可回查的标注剔除（与 strip_unmapped_citations 同口径）；日期按展示时区
    （worker 容器多为 UTC，不跟随容器本地时区）。纯展示转换：answer 原文
    （评测契约）保留 [msg:ID] 标注不变。
    """
    from datetime import datetime, timedelta, timezone

    tz = timezone(timedelta(hours=tz_offset_hours))

    def _fmt_day(msg: dict[str, Any]) -> str:
        try:
            dt = datetime.fromtimestamp(int(msg.get("msgCreateTime") or 0) / 1000, tz=tz)
            return f"{dt.month}月{dt.day}日"
        except (ValueError, OSError, OverflowError):
            return ""

    def _inline(text: str) -> str:
        def _sub(m: re.Match[str]) -> str:
            mid = m.group(1)
            msg = by_id.get(mid)
            if msg is None:  # 不在获准来源集合：剔除，不给用户展示不可跳转的标注
                return ""
            nick = msg.get("fromNickname") or msg.get("fromUserId") or "?"
            day = _fmt_day(msg)
            return f"（{day} {nick}）" if day else f"（{nick}）"

        replaced = MSG_TAG.sub(_sub, text or "")
        # 模型在句末堆叠多条引用时会产生相邻重复的「（…）」：折叠为单个
        return re.sub(r"(（[^（）]{1,32}）)\1+", r"\1", replaced)

    return _inline


def _trace(tag: str, payload: dict[str, Any]) -> None:
    """F11：业务链路在线轨迹（结构化单行 → worker stdout/docker logs）。

    内容绑定真实任务上下文（taskId/授权 grantId/工具 ID 与参数/授权执行载荷），
    供"经 Java 授权读取的完整在线往返"取证；不含任何凭据。
    """
    import sys

    try:
        line = json.dumps(payload, ensure_ascii=False, default=str)
        print(f"[qa-trace] {tag} {line[:4000]}", flush=True)
    except Exception:
        pass


def run_qa_flow(*, task_id: str, request: dict[str, Any], ctx: QaContext) -> dict[str, Any]:
    """E3：异常路径同样落 finalize(error)——失败轨迹不得缺失。"""
    tracer = getattr(ctx, "tracer", None)
    try:
        return _run_qa_inner(task_id=task_id, request=request, ctx=ctx)
    except Exception as exc:
        if tracer is not None:
            tracer.event("flow_error", error_type=type(exc).__name__,
                         code=getattr(exc, "code", None))
            tracer.finalize("error")
        raise


def _run_qa_inner(*, task_id: str, request: dict[str, Any], ctx: QaContext) -> dict[str, Any]:
    question = str(request.get("question") or "").strip()
    # 安全（独立复核 2026-10-08）：群公开任务标记——个人数据工具分发时拒绝
    ctx.group_public = str(request.get("mode") or "") == "GROUP_PUBLIC"
    if not question:
        raise FlowError("INTERNAL_ERROR", "缺少 question", retryable=False)
    history = request.get("history") or []
    _trace("task_input", {
        "taskId": task_id, "grantId": ctx.grant_id, "question": question,
        "history_entries": len(history), "history": history[-6:],
    })
    ctx.events.status("RETRIEVING")
    ctx.deadline.check()

    candidates, source_ids = retrieve_candidates(ctx, question)
    ctx.source_ids = set(source_ids)
    tracer = getattr(ctx, "tracer", None)
    _ca_sp = tracer.span("context_assembly") if tracer is not None else None
    context_block = build_context_block(candidates)
    if _ca_sp is not None:
        _ca_sp.attr("messages", len(candidates))
        _ca_sp.attr("chars", len(context_block))
        _ca_sp.attr("char_budget", CONTEXT_CHAR_BUDGET)
        _ca_sp.close()
    history_block = "\n".join(
        f"{'问' if h.get('role') == 'user' else '答'}：{h.get('content', '')}"
        for h in history[-6:]
    )

    # R5：原生工具受控循环（非流式 complete + tools；轮数/每轮调用数受限）
    messages: list[ChatMessage] = [
        ChatMessage(role="system", content=SYSTEM_PROMPT),
        ChatMessage(role="user", content=(
            (f"【此前对话】\n{history_block}\n\n" if history_block else "")
            + (f"【可依据的消息原文】\n{context_block}\n\n" if context_block
               else "【可依据的消息原文】\n（暂无检索结果）\n\n")
            + f"【问题】{question}")),
    ]

    answer_text = ""
    tool_round = 0
    had_trailing_tool = False
    # E-UX：行内引用人话化（[msg:ID] → （M月D日 昵称））——by_id 随工具轮新来源
    # 原地扩充，闭包始终看到最新授权集合
    by_id = {str(m["msgId"]): m for m in candidates}
    _inline = build_inline_citation(by_id, ctx.display_tz_offset_hours)
    # 安全（独立复核 2026-10-08）：群公开任务的回答会发布到群里——
    # 个人数据工具（好友/最近联系人/朋友圈，仅本人数据）不得对群公开任务声明；
    # 工具分发侧同样拒绝（双保险，不依赖模型提示词）。
    effective_tools = [
        t for t in TOOLS if t.name not in personal_tools()
    ] if str(request.get("mode") or "") == "GROUP_PUBLIC" else TOOLS
    # R0-5：暴露给模型的原生工具声明随任务留痕（往返对账的"请求侧"）
    _trace("tools_declared", {"taskId": task_id, "tools": TOOLS})

    def _gate_check() -> None:
        """F05：每次模型返回后 / 每次工具执行前 / 最终产出前的门禁检查点。"""
        ctx.deadline.check()  # 超时（含模型调用期间过期）
        ctx.renew_lease(force=True)  # 租约接管 → LEASE_LOST（关键点绕过节流）
        if ctx.stop is not None and ctx.stop.tripped:
            ctx.stop.check()
        if ctx.events.is_cancelled():
            raise FlowError("CANCELLED", "任务已取消", retryable=False)

    while True:
        _gate_check()
        if tool_round == 0:
            ctx.events.status("GENERATING")
        # E-UX：真流式——带工具声明的流式调用，文本按句缓冲净化后逐段下发；
        # 模型发起工具调用时 TOOL_ROUND 事件重置客户端已展示文本（协议既有语义）。
        # 模型未实现 stream_with_tools 时（第三方/测试桩）回退非流式委托。
        # F05：适配器内部的空流重试同样受执行门禁约束（取消/超时/接管即停）。
        stop_check = build_stop_check(ctx)
        stream_call = getattr(ctx.model, "stream_with_tools", None)
        pieces = (stream_call(messages, tools=effective_tools, stop_check=stop_check)
                  if callable(stream_call)
                  else stream_with_tools_via_complete(ctx.model, messages, effective_tools, stop_check))
        raw_text = ""          # 模型本轮原始累积（回传/净化对账用）
        streamed_len = 0       # 已流式下发的展示字符数（留痕）
        sentence_buf = ""
        tool_calls: tuple[ToolCallRequest, ...] = ()
        finish_reason: str | None = None
        model_usage = None
        for piece in pieces:
            if piece.kind == "text":
                raw_text += piece.delta
                sentence_buf += piece.delta
                while True:
                    head, sentence_buf = _flush_slice(sentence_buf)
                    if not head:
                        break
                    shown = _inline(strip_tool_syntax(head)[0])
                    if shown:
                        streamed_len += len(shown)
                        if not ctx.events.text_delta(shown):
                            raise FlowError("CANCELLED", "任务已取消（事件写入失败）",
                                            retryable=False)
                continue
            tool_calls = piece.tool_calls
            finish_reason = piece.finish_reason
            model_usage = piece.usage
        # F05：流式返回后立即复核门禁（模型期间取消/超时/接管不得继续）
        _gate_check()
        _trace("model_response", {
            "taskId": task_id, "round": tool_round,
            "finish_reason": finish_reason,
            "tool_calls": [{"id": c.id, "name": c.name, "arguments": c.arguments}
                           for c in tool_calls],
            "usage": model_usage.as_dict() if model_usage else None,
            "streamed_chars": streamed_len,
        })
        if tracer is not None:
            tracer.event("model_call", round=tool_round,
                         model=ctx.model.name(),
                         prompt_version=PROMPT_VERSION,
                         finish_reason=finish_reason,
                         tool_calls=len(tool_calls),
                         streamed_chars=streamed_len,
                         total_tokens=(model_usage.as_dict() or {}).get("total_tokens")
                         if model_usage else None)
        if tool_calls:
            if tool_round >= MAX_TOOL_ROUNDS:
                # 轮数预算耗尽：不再执行，以已有资料作答（引用核对兜底），不悬挂
                had_trailing_tool = True
                break
            tool_round += 1
            # 已流式下发的正文前奏作废：通知订阅端重置展示文本（新一轮答案）
            ctx.events.status(f"TOOL_ROUND:{tool_round}")
            # F06：assistant 消息声明全部调用，结果消息也必须全量回传（ID 对应完整）；
            # 执行上限=每轮 2，超出部分回传明确的"未执行"结果（协议允许，模型可见）
            messages.append(ChatMessage(role="assistant", content=raw_text or None,
                                        tool_calls=tool_calls))
            executed = tool_calls[:MAX_TOOL_CALLS_PER_ROUND]
            skipped = tool_calls[MAX_TOOL_CALLS_PER_ROUND:]
            results: list[str] = []
            outbound: list[dict[str, Any]] = []
            for call in executed:
                _gate_check()  # F05：每次工具执行前
                # E3/P1-5a：span 包住工具执行本体（此前包的是事后 attr 登记段）
                _tool_sp = (tracer.span("tool_exec", call_id=call.id, tool=call.name)
                            if tracer is not None else None)
                result_json = _dispatch_tool(ctx, call)
                # F11：授权执行轨迹（同 ID 回传载荷原文，Java 侧边界内数据）
                try:
                    _trace("tool_authorized_execute", {
                        "taskId": task_id, "call_id": call.id, "name": call.name,
                        "arguments": call.arguments,
                        "result": json.loads(result_json)})
                except Exception:
                    pass
                if _tool_sp is not None:
                    # 工具步骤（名称/调用 ID/参数摘要/结果条数；不记结果正文）
                    try:
                        _tool_sp.attr("result_count", len(
                            (json.loads(result_json) or {}).get("messages") or []))
                    except Exception:
                        _tool_sp.attr("result_count", 0)
                    _tool_sp.attr("error", _json_error_of(result_json))
                    _tool_sp.close()
                results.append(result_json)
            for call in skipped:
                if tracer is not None:
                    with tracer.span("tool_exec", call_id=call.id,
                                     tool=call.name) as sp:
                        sp.record["status"] = "skipped"
                        sp.attr("reason", "over-round-limit")
                results.append(json.dumps(
                    {"error": "未执行：超出每轮 2 个工具调用的上限"},
                    ensure_ascii=False))
            # F07（round-3）：过滤集合=完整获准来源（初始核验 ∪ 本轮工具新登记），
            # 而非仅本轮新增——已检索到的来源补查上下文时不得被误杀为不可用；
            # 预算外未登记的消息仍被剔除（模型看到的=最终 sources，round-2 语义保持）
            fresh = _collect_tool_messages(results, candidates)
            fresh_ids = {str(m["msgId"]) for m in fresh}
            allowed_ids = set(ctx.source_ids) | fresh_ids
            if fresh:
                candidates = candidates + fresh
                ctx.source_ids.update(fresh_ids)
                by_id.update({str(m["msgId"]): m for m in fresh})
                context_block = build_context_block(candidates)
            for call, result_json in zip(executed + skipped,
                                         results):
                filtered = _filter_result_to_sources(result_json, allowed_ids)
                # R0-5：出站载荷按调用 ID 逐条留痕（授权过滤后的最终内容，
                # 含超额"未执行"错误）——dispatch 原始日志不等于出站载荷
                outbound.append({"tool_call_id": call.id, "name": call.name,
                                 "content": filtered})
                messages.append(ChatMessage(role="tool", content=filtered,
                                            tool_call_id=call.id, name=call.name))
            # R0-5：本次工具轮的完整出站结果（下一次模型请求所见）原样留痕
            _trace("tool_results_outbound", {
                "taskId": task_id, "round": tool_round,
                "next_request_tool_results": outbound})
            continue
        answer_text = raw_text
        if tracer is not None:
            # E3：模型未发起工具调用 → 显式记零次（不冒充执行过工具）
            tracer.mark_skipped("tool_exec", reason="zero-tool-calls")
        break

    # F05：最终产出前最后一次门禁（含过期 deadline——超时不得产出成功答案）
    _gate_check()

    # 输出卫生：预算尽时模型可能在正文里残留工具语法——剥离，不给用户调试语法
    answer_text, stripped_tail = strip_tool_syntax(answer_text)
    had_trailing_tool = had_trailing_tool or stripped_tail
    if not answer_text.strip():
        answer_text = "资料不足：未能在会话中找到可回答该问题的依据。"

    # 引用核对：只保留来自本次获准来源集合的引用（不信任模型编造 ID）；
    # F07：删除"前 3 条候选兜底"——不得用无关来源替代模型实际依据
    cited = MSG_PATTERN.findall(answer_text)
    citations = [
        {"msgId": mid,
         "msgCreateTime": int(by_id[mid].get("msgCreateTime") or 0) if mid in by_id else 0,
         # E-UX：pill/群内依据的人话素材（日期由客户端按本地时区渲染）
         "fromNickname": (by_id[mid].get("fromNickname")
                          or by_id[mid].get("fromUserId") or "?") if mid in by_id else "?",
         "summary": ((by_id[mid].get("msgContent") or "")[:24]) if mid in by_id else "",
         # M3：来源会话（scope=ALL 跨会话引用回跳定位用；单会话恒为当前 chatId）
         "chatId": str(by_id[mid].get("chatId") or "") if mid in by_id else ""}
        for mid in dict.fromkeys(cited) if mid in ctx.source_ids
    ]

    # 引用卫生（round-3 收尾）：正文里不可回查的 [msg:ID]（幻觉段落号/编造 ID）
    # 与 citations 过滤同口径剔除，不给用户展示无法跳转的引用标注
    answer_text, unmapped = strip_unmapped_citations(answer_text, ctx.source_ids)
    if unmapped:
        _trace("unmapped_citations_stripped", {"taskId": task_id, "removed": unmapped})
    if tracer is not None:
        # E3：结果校验步骤（引用核对/净化计数）
        with tracer.span("citation_check") as sp:
            sp.attr("cited_kept", len(citations))
            sp.attr("unmapped_stripped", unmapped)
            sp.attr("sources", len(ctx.source_ids))
    if not answer_text.strip():
        answer_text = "资料不足：未能在会话中找到可回答该问题的依据。"

    # E-UX：展示版正文——行内引用人话化后的权威全文。流式句段已按近似规则下发，
    # result 事件到达时客户端以本字段整体替换（协议既有语义），任何流中差异被修正。
    # answer 原文保留 [msg:ID] 标注（评测契约与 rule 检查口径不变）。
    answer_display = _inline(answer_text).strip() or answer_text

    sufficient = bool(candidates) and "资料不足" not in answer_text and not had_trailing_tool
    result = {
        "answer": answer_text,
        "answer_display": answer_display,
        "question": question,
        "sufficient": sufficient,
        "citations": citations,
        "sources": sorted(ctx.source_ids),
        "tool_rounds": tool_round,
        "prompt_version": PROMPT_VERSION,
    }
    _trace("final_answer", {"taskId": task_id, "answer": answer_text,
                            "citations": citations, "sources": sorted(ctx.source_ids),
                            "tool_rounds": tool_round, "prompt_version": PROMPT_VERSION})
    if tracer is not None:
        tracer.finalize("ok")
    # 写入失败（事件通道被取消方清空）= 任务已取消：不再返回伪成功结果
    if not ctx.events.emit("result", {"result": result}):
        raise FlowError("CANCELLED", "任务已取消（事件写入失败）", retryable=False)
    return result
