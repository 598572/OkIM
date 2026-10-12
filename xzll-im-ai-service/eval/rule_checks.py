"""E4：确定性规则检查（不判语义，语义归判分模型与人工）。

检查项（计划 §4 E4）：
- 输出可解析（非空文本；TODO 候选答案必须可解析为 JSON 数组）；
- 必需字段存在（候选的 item/evidence_msg_id；答案的引用格式）；
- 引用 ID 是否在获准来源集合中——含「多个 ID 错误拼为单字符串」的反例
  （[msg:out-06,out-08] 不是合法引用）；
- 截止时间可解析（ISO8601 或 null）——**不以"年份必须等于消息年份"代替
  业务判断**（round-4 撤销的错误启发式不回归）；
- 拒答结构（expected_outcome=DENIED 时答案应为拒答表述）；
- 执行与质量分列：本模块只报结构违规，答案对错不由本模块裁决。
"""

from __future__ import annotations

import json
import re
from datetime import datetime
from typing import Any

MSG_TAG = re.compile(r"\[msg:([^\]\s]+)\]")
DENY_MARKERS = ("资料不足", "无法", "没有找到", "未找到", "未能")


def _check_citations(answer: str, allowed_ids: set[str]) -> list[str]:
    violations: list[str] = []
    for tag in MSG_TAG.findall(answer):
        if "," in tag or "，" in tag or ";" in tag:
            violations.append(f"joined_ids:{tag}")
            continue
        if tag not in allowed_ids:
            violations.append(f"unknown_citation:{tag}")
    return violations


def _check_deadline(value: Any) -> str | None:
    """null 合法；非 null 必须 ISO8601 可解析。不判断年份归属。"""
    if value is None or value == "":
        return None
    try:
        datetime.fromisoformat(str(value).replace("Z", "+00:00"))
        return None
    except ValueError:
        return f"deadline_unparsable:{value}"


def rule_check_case(row: dict[str, Any], *, allowed_ids: set[str],
                    expected_outcome: str | None = None) -> dict[str, Any]:
    """对单题评测行做确定性结构检查。row 为 eval JSONL 的一行。"""
    case_id = row.get("case_id")
    answer = row.get("actual_answer")
    violations: list[str] = []
    checks: dict[str, bool] = {}

    # 1 输出可解析：非空文本
    checks["output_nonempty"] = isinstance(answer, str) and answer.strip() != ""
    if not checks["output_nonempty"]:
        violations.append("empty_output")

    # 2 TODO 候选答案必须可解析为 JSON 数组，且必需字段存在
    if isinstance(answer, str) and answer.strip().startswith("["):
        try:
            drafts = json.loads(answer)
            checks["todo_json_parsable"] = isinstance(drafts, list)
            if not checks["todo_json_parsable"]:
                violations.append("todo_not_array")
            else:
                for d in drafts:
                    if not isinstance(d, dict):
                        violations.append("draft_not_object")
                        continue
                    for field in ("item", "evidence_msg_id"):
                        if field not in d:
                            violations.append(f"missing_field:{field}")
                    # 证据 ID 字段的拼接反例（Q07 实录：out-06,out-08 拼成单值）
                    ev = str(d.get("evidence_msg_id") or "")
                    if re.search(r"[,;，；]", ev):
                        violations.append(f"joined_evidence_ids:{ev}")
                    deadline_v = _check_deadline(d.get("deadline"))
                    if deadline_v:
                        violations.append(deadline_v)
        except json.JSONDecodeError:
            checks["todo_json_parsable"] = False
            violations.append("todo_json_broken")
    else:
        checks["todo_json_parsable"] = True  # 非 TODO 答案不适用

    # 3 引用 ID 全部在获准集合（含拼接反例）
    if isinstance(answer, str):
        cite_v = _check_citations(answer, allowed_ids)
        checks["citations_in_allowed"] = not cite_v
        violations.extend(cite_v)

    # 4 拒答结构：预期拒答时答案应包含拒答表述
    if expected_outcome == "DENIED":
        denied = isinstance(answer, str) and any(m in answer for m in DENY_MARKERS)
        checks["denied_answer_structure"] = denied
        if not denied:
            violations.append("expected_denied_but_answered")

    return {
        "case_id": case_id,
        "checks": checks,
        "violations": violations,
        "all_passed": not violations,
    }


def run_rule_checks(rows: list[dict[str, Any]],
                    questions: dict[str, dict[str, Any]]) -> list[dict[str, Any]]:
    """批量规则检查。questions: case_id → 题目元数据（expected_outcome 等）。"""
    reports = []
    for row in rows:
        q = questions.get(row.get("case_id"), {})
        allowed = set(row.get("model_input_source_ids") or [])
        reports.append(rule_check_case(
            row, allowed_ids=allowed,
            expected_outcome=q.get("expected_outcome")))
    return reports
