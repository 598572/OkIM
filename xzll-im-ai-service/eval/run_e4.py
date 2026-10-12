"""E4 对冻结批次（r4 30 题）的真实运行：规则检查 + 判分模型 + 三列对照。

用法（工作目录 xzll-im-ai-service/，真实判分模型凭据经环境注入）：
  .venv/bin/python eval/run_e4.py --run-dir ../artifacts/im-message-assistant/CH12-REWORK/round-4 \
      --out ../artifacts/im-message-assistant/CH12-ENHANCE/round-1/evaluation
产出：rule-r4.jsonl / judge-r4.jsonl / judge-report.md（含一致率与分歧明细）。
不覆盖旧评测文件；判分仅辅助意见，不改人工判定。
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

from eval.judge_report import build_report, format_report
from eval.judge_runner import judge_one
from eval.rule_checks import run_rule_checks

REPO = Path(__file__).resolve().parents[2]
DATA = REPO / "docs" / "plans" / "im-message-assistant" / "teaching-data"


def _load_jsonl(p: Path) -> list[dict]:
    return [json.loads(l) for l in p.read_text(encoding="utf-8").splitlines() if l.strip()]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--run-dir", required=True, help="冻结批次目录（eval/r4-*.jsonl 所在）")
    ap.add_argument("--out", required=True)
    ap.add_argument("--skip-judge", action="store_true", help="只跑规则检查")
    args = ap.parse_args()
    run_dir = Path(args.run_dir)
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    rows = _load_jsonl(run_dir / "eval" / "r4-dev18.jsonl") + \
        _load_jsonl(run_dir / "eval" / "r4-holdout12.jsonl")
    questions: dict[str, dict] = {}
    corpus: dict[str, dict] = {}
    for name in ("development.jsonl", "holdout.jsonl"):
        p = DATA / name
        if p.exists():
            for q in _load_jsonl(p):
                questions[q["id"]] = q
    for q in _load_jsonl(DATA / "messages.jsonl"):
        corpus[q["id"]] = q

    # 1 规则检查（确定性，本地执行）
    rule_rows = run_rule_checks(rows, questions)
    (out / "rule-r4.jsonl").write_text(
        "\n".join(json.dumps(r, ensure_ascii=False) for r in rule_rows) + "\n",
        encoding="utf-8")
    failed = [r for r in rule_rows if not r["all_passed"]]
    print(f"[rule] {len(rule_rows)} 题，结构违规 {len(failed)} 题："
          + json.dumps([{"case_id": r["case_id"], "violations": r["violations"]}
                        for r in failed], ensure_ascii=False))

    if args.skip_judge:
        return

    # 2 判分模型（真实供应商；答案与原文当作待检查数据）
    from app.adapters.chat import OpenAICompatChatModel
    from app.config import Settings

    settings = Settings()
    if settings.chat_provider != "openai_compat" or not settings.chat_api_key:
        raise SystemExit("需要真实判分模型环境（AI_CHAT_* 环境变量）")
    # 判分是分类任务：禁思考（V4.1-Flash reasoning 会耗尽输出预算致 JSON 截断，
    # 第12章已知根因）+ 充足输出预算 + 长超时（判分输入含全部获准原文）
    model = OpenAICompatChatModel(base_url=settings.chat_base_url,
                                  api_key=settings.chat_api_key,
                                  model=settings.chat_model,
                                  timeout_seconds=180.0,
                                  max_output_tokens=2048,
                                  extra_body={"thinking": {"type": "disabled"}})
    judge_rows = []
    for row in rows:
        q = questions.get(row["case_id"], {})
        allowed = [str(i) for i in (row.get("model_input_source_ids") or [])]
        evidence = {i: (corpus.get(i) or {}).get("text", "（原文缺失）")
                    for i in allowed}
        # P1-6：判分输入补齐消息时间/发言人（数据集元数据已回填）
        evidence_meta = {i: {"msgCreateTime": (corpus.get(i) or {}).get("msgCreateTime"),
                             "fromNickname": (corpus.get(i) or {}).get("fromNickname")}
                         for i in allowed}
        answer = row.get("actual_answer") or ""
        # TODO 候选答案整体是 JSON：判分输入保持原样（判分器按数据检查）
        judge_rows.append(judge_one(
            model, case_id=row["case_id"],
            question=q.get("question", ""),
            required_claims=q.get("required_claims") or [],
            evidence=evidence, answer=answer,
            evidence_meta=evidence_meta,
            task_context="本答案来自 IM 消息助手对指定会话范围的问答（QUESTION 任务）"))
        print(f"[judge] {row['case_id']} -> {judge_rows[-1].get('verdict')} "
              f"{judge_rows[-1].get('error') or ''}", flush=True)
    # 未判定题（供应商瞬时失败）自动重试一轮；首轮失败保留在 attempts 可追溯
    for i, jr in enumerate(judge_rows):
        if jr.get("verdict") == "NOT_JUDGED" and \
                (jr.get("error") or "").startswith("provider_error"):
            row = rows[i]
            q = questions.get(row["case_id"], {})
            allowed = [str(x) for x in (row.get("model_input_source_ids") or [])]
            evidence = {x: (corpus.get(x) or {}).get("text", "（原文缺失）")
                        for x in allowed}
            evidence_meta = {x: {"msgCreateTime": (corpus.get(x) or {}).get("msgCreateTime"),
                                 "fromNickname": (corpus.get(x) or {}).get("fromNickname")}
                             for x in allowed}
            first = dict(jr)
            jr2 = judge_one(model, case_id=row["case_id"],
                            question=q.get("question", ""),
                            required_claims=q.get("required_claims") or [],
                            evidence=evidence, answer=row.get("actual_answer") or "",
                            evidence_meta=evidence_meta,
                            task_context="本答案来自 IM 消息助手对指定会话范围的问答（QUESTION 任务）")
            jr.clear()
            jr.update(jr2)
            jr["attempts"] = [first]
            print(f"[judge-retry] {row['case_id']} -> {jr.get('verdict')} "
                  f"{jr.get('error') or ''}", flush=True)
    (out / "judge-r4.jsonl").write_text(
        "\n".join(json.dumps(r, ensure_ascii=False) for r in judge_rows) + "\n",
        encoding="utf-8")

    # 3 三列对照（人工判定 = R0-4 结构化终判）
    human_rows = _load_jsonl(out / "judgment-r4-items.jsonl")
    report = build_report(rule_rows=rule_rows, judge_rows=judge_rows,
                          human_rows=human_rows)
    md = ("# E4 三列对照（r4 冻结批次 30 题）\n\n判分模型="
          f"{model.name()} 提示词版本=judge-v1；人工判定=judgment-r4-items.jsonl"
          "（R0-4 终判）。判分仅辅助意见，不修改人工裁决。\n\n```\n"
          + format_report(report) + "\n```\n\n逐题：\n\n"
          + "| 题 | 规则 | 模型建议 | 人工 | 一致 |\n|---|---|---|---|---|\n"
          + "\n".join(f"| {i['case_id']} | {i['rule']} | {i['judge']}"
                      f"{('（' + i['judge_error'] + '）') if i.get('judge_error') else ''}"
                      f" | {i['human']} | {i['agree']} |" for i in report["items"])
          + "\n")
    (out / "judge-report.md").write_text(md, encoding="utf-8")
    print(f"[report] 一致率={report['agreement_rate']} 分歧={len(report['disagreements'])} "
          f"未判定={len(report['unjudged'])}")


if __name__ == "__main__":
    main()
