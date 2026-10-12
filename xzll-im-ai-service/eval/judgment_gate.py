"""评测工件一致性门禁（R0-4，计划 E4 门禁的首块）。

背景：round-4 汇总行手写 "PASS 23 / PARTIAL 3 / FAIL 3"（合计 29），与逐题标签
展开的 24/3/3=30 不符——手写第二套计数是计数漂移的根源。

规则（计划 §4 E4：工件一致性门禁）：
- 逐题判定唯一、与批次冻结题号集合完全一致（多/少/重复一律拒绝）；
- 判定枚举合法（PASS/PARTIAL/FAIL/NOT_JUDGED）；
- 各类别计数之和等于实际题数；usage 完整性合计一致；
- 汇总只由逐题数据生成，不手写第二套计数。

边界：本模块只做结构一致性；判词本身的正确性归人工/模型复核（E4 judge）。
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from pathlib import Path

VERDICTS = {"PASS", "PARTIAL", "FAIL", "NOT_JUDGED"}
USAGE_STATES = {"complete", "partial", "unknown", None}

# 冻结题号集合：CH12-E 教学评测固定 30 题（Q01~Q30）。
FROZEN_FULL30 = {f"Q{i:02d}" for i in range(1, 31)}


@dataclass
class GateError(Exception):
    """门禁拒绝原因（发生即拒绝发布完整汇总）。"""

    reason: str


@dataclass
class GateReport:
    total: int
    counts: dict[str, int]
    usage: dict[str, int]
    partial_list: list[str]
    fail_list: list[str]
    not_judged_list: list[str] = field(default_factory=list)
    issues: list[str] = field(default_factory=list)


def load_judgments(path: Path) -> list[dict]:
    items = []
    for lineno, line in enumerate(Path(path).read_text(encoding="utf-8").splitlines(), 1):
        line = line.strip()
        if not line:
            continue
        try:
            items.append(json.loads(line))
        except json.JSONDecodeError as e:
            raise GateError(f"第{lineno}行不是合法 JSON: {e}") from e
    return items


def gate(items: list[dict], frozen_set: set[str] | None = None) -> GateReport:
    """校验逐题判定并生成汇总。任何结构不一致都抛 GateError。"""
    frozen = FROZEN_FULL30 if frozen_set is None else frozen_set

    qids = [it.get("case_id") for it in items]
    dup = sorted({q for q in qids if qids.count(q) > 1})
    if dup:
        raise GateError(f"题号重复: {dup}")
    if len(items) != len(frozen):
        raise GateError(f"题数 {len(items)} 与冻结清单 {len(frozen)} 不一致")
    missing = sorted(frozen - set(qids))
    extra = sorted(set(qids) - frozen)
    if missing:
        raise GateError(f"缺题: {missing}")
    if extra:
        raise GateError(f"混入冻结清单之外的题: {extra}")

    counts = {v: 0 for v in VERDICTS}
    usage = {"complete": 0, "partial": 0, "unknown": 0, "无值": 0}
    partial_list, fail_list, not_judged_list = [], [], []

    for it in items:
        verdict = it.get("verdict")
        if verdict not in VERDICTS:
            raise GateError(f"{it.get('case_id')} 判定枚举非法: {verdict!r}")
        counts[verdict] += 1
        if verdict == "PARTIAL":
            partial_list.append(it["case_id"])
        elif verdict == "FAIL":
            fail_list.append(it["case_id"])
        elif verdict == "NOT_JUDGED":
            not_judged_list.append(it["case_id"])
        u = (it.get("usage") or {}).get("completeness")
        if u not in USAGE_STATES:
            raise GateError(f"{it['case_id']} 用量完整性枚举非法: {u!r}")
        usage["无值" if u is None else u] += 1

    if sum(counts.values()) != len(items):
        raise GateError("计数之和与题数不一致（不应发生，防御性检查）")
    if sum(usage.values()) != len(items):
        raise GateError("用量合计与题数不一致")

    return GateReport(total=len(items), counts=counts, usage=usage,
                      partial_list=partial_list, fail_list=fail_list,
                      not_judged_list=not_judged_list)


def format_summary_md(report: GateReport) -> str:
    """汇总文本只由逐题数据生成——这是对"手写计数"的结构性禁令。"""
    lines = [
        f"- **PASS {report.counts['PASS']} / PARTIAL {report.counts['PARTIAL']}"
        f" / FAIL {report.counts['FAIL']}"
        + (f" / NOT_JUDGED {report.counts['NOT_JUDGED']}" if report.counts['NOT_JUDGED'] else "")
        + f"**（合计 {report.total}，由逐题判定生成）",
        f"- PARTIAL：{'、'.join(report.partial_list) or '无'}；"
        f"FAIL：{'、'.join(report.fail_list) or '无'}"
        + (f"；未判定：{'、'.join(report.not_judged_list)}" if report.not_judged_list else ""),
        f"- usage 口径：complete {report.usage['complete']} / partial {report.usage['partial']}"
        f" / unknown {report.usage['unknown']} / 未执行无值 {report.usage['无值']}",
    ]
    return "\n".join(lines)
