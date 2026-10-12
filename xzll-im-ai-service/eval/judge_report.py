"""E4：规则结果／模型建议／人工判定 三列对照报告。

产出（计划 §4 E4 验收）：
- 逐题对照（含一致/分歧标注）；汇总由逐题数据生成（不手写第二套计数）；
- 一致率（NOT_JUDGED 不进分母）、分歧明细、人工失败/部分但模型建议 PASS 的
  数量与清单、未判定清单。
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any


def load_jsonl(path: Path | str) -> list[dict[str, Any]]:
    return [json.loads(l) for l in Path(path).read_text(encoding="utf-8").splitlines()
            if l.strip()]


def build_report(*, rule_rows: list[dict[str, Any]], judge_rows: list[dict[str, Any]],
                 human_rows: list[dict[str, Any]]) -> dict[str, Any]:
    rules = {r["case_id"]: r for r in rule_rows}
    judges = {r["case_id"]: r for r in judge_rows}
    humans = {r["case_id"]: r for r in human_rows}
    case_ids = sorted(set(rules) | set(judges) | set(humans))

    items: list[dict[str, Any]] = []
    agree = judged = 0
    for cid in case_ids:
        rule_v = "PASS" if (rules.get(cid) or {}).get("all_passed") else "RULE_FAIL"
        jrow = judges.get(cid) or {}
        judge_v = jrow.get("verdict", "MISSING")
        hrow = humans.get(cid) or {}
        human_v = hrow.get("verdict", "MISSING")
        item = {
            "case_id": cid,
            "rule": rule_v,
            "rule_violations": (rules.get(cid) or {}).get("violations") or [],
            "judge": judge_v,
            "judge_error": jrow.get("error"),
            "human": human_v,
        }
        if judge_v != "NOT_JUDGED" and judge_v != "MISSING" and human_v != "MISSING":
            judged += 1
            item["agree"] = (judge_v == human_v)
            agree += item["agree"]
        else:
            item["agree"] = None
        items.append(item)

    unjudged = [i["case_id"] for i in items
                if i["judge"] in ("NOT_JUDGED", "MISSING")]
    human_fail_model_pass = [
        {"case_id": i["case_id"], "human": i["human"], "judge": i["judge"]}
        for i in items
        if i["human"] in ("FAIL", "PARTIAL") and i["judge"] == "PASS"]
    disagreements = [
        {"case_id": i["case_id"], "rule": i["rule"], "judge": i["judge"],
         "human": i["human"]}
        for i in items if i["agree"] is False]

    return {
        "items": items,
        "total": len(items),
        "judged": judged,
        "agreement_rate": round(agree / judged, 4) if judged else None,
        "disagreements": disagreements,
        "human_fail_model_pass": human_fail_model_pass,
        "unjudged": unjudged,
    }


def format_report(report: dict[str, Any]) -> str:
    lines = [
        f"逐题对照（共 {report['total']} 题，可判 {report['judged']} 题）：",
        f"  模型建议 vs 人工判定一致率 = {report['agreement_rate']}",
        f"  分歧 {len(report['disagreements'])} 项：",
    ]
    for d in report["disagreements"]:
        lines.append(f"    - {d['case_id']}: rule={d['rule']} judge={d['judge']}"
                     f" human={d['human']}")
    lines.append(f"  人工 FAIL/PARTIAL 但模型建议 PASS {len(report['human_fail_model_pass'])} 项：")
    for d in report["human_fail_model_pass"]:
        lines.append(f"    - {d['case_id']}: human={d['human']} judge={d['judge']}")
    lines.append(f"  未判定 {len(report['unjudged'])} 项：{('、'.join(report['unjudged'])) or '无'}")
    return "\n".join(lines)
