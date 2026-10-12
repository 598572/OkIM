"""E5：评测批次受控导入（离线 JSONL → Mongo 查询集合）。

导入前复用 E4/R0-4 工件门禁（judgment_gate）：题号集合与批次冻结清单完全
一致、无重复、判定枚举合法、计数和一致——门禁不过拒绝导入（不接受
"表有30题、汇总只有29题"的批次）。同 run_id 同内容幂等；内容冲突明确报错。

用法：
  .venv/bin/python eval/import_eval.py --db mongodb://127.0.0.1:27017 --dbname im_ai_service \
      --run-id r4-final --batch-file <逐题判定 jsonl> --items-file <逐题 jsonl（可选 judge/rule 合并）>
CLI 执行身份经 --operator 参数显式声明（写入审计字段）。
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from eval.judgment_gate import gate  # noqa: E402


def _load_jsonl(p: Path) -> list[dict]:
    return [json.loads(l) for l in p.read_text(encoding="utf-8").splitlines()
            if l.strip()]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--mongo-uri", required=True)
    ap.add_argument("--dbname", default="im_ai_service")
    ap.add_argument("--run-id", required=True)
    ap.add_argument("--batch-file", required=True, help="逐题判定 JSONL（门禁输入）")
    ap.add_argument("--items-file", default=None, help="逐题扩展 JSONL（rule/judge 列）")
    ap.add_argument("--operator", required=True, help="导入执行身份（审计）")
    args = ap.parse_args()

    items = _load_jsonl(Path(args.batch_file))
    report = gate(items)  # 门禁：题号唯一/冻结清单一致/枚举合法/计数一致
    print(f"[gate] {report}")

    from pymongo import MongoClient

    client = MongoClient(args.mongo_uri)
    db = client[args.dbname]
    batches = db["ai_eval_batches"]
    eval_items = db["ai_eval_items"]

    content_hash = hashlib.sha256(
        json.dumps(items, ensure_ascii=False, sort_keys=True).encode()).hexdigest()[:16]
    existing = batches.find_one({"run_id": args.run_id})
    if existing is not None:
        if existing.get("content_hash") == content_hash:
            print(f"[import] 幂等：run_id={args.run_id} 同内容已导入，跳过")
            return
        raise SystemExit(f"[import] 内容冲突：run_id={args.run_id} 已存在且内容不同")

    batch_doc = {
        "run_id": args.run_id,
        "schema_version": 1,
        "content_hash": content_hash,
        "imported_at_ms": time.time_ns() // 1_000_000,
        "operator": args.operator,
        "summary": {"pass": report.counts["PASS"], "partial": report.counts["PARTIAL"],
                    "fail": report.counts["FAIL"],
                    "not_judged": report.counts["NOT_JUDGED"],
                    "total": report.total,
                    "usage": report.usage},
    }
    for it in items:
        doc = {**it, "run_id": args.run_id, "schema_version": 1}
        eval_items.update_one({"run_id": args.run_id, "case_id": it["case_id"]},
                              {"$set": doc}, upsert=True)
    batches.insert_one(batch_doc)
    print(f"[import] run_id={args.run_id} {report.total} 题导入完成 "
          f"by {args.operator}")


if __name__ == "__main__":
    main()
