"""P1-6 前置：30 题冻结数据集回填消息时间/发言人元数据（作者批准口径）。

口径（作者确认前不执行）：题目文本/必需事实/获准原文 ID 三要素**不变**；
仅为 messages.jsonl 每条原文从 Mongo 原始消息回填 msgCreateTime 与
fromNickname 两个字段（ID 不变）。写回前自动备份原文件。

用法（工作目录 xzll-im-ai-service/，需 AI_MONGO_* 或本地 Mongo 可连）：
  .venv/bin/python eval/backfill_dataset_meta.py [--data eval/data] [--apply]

默认 dry-run（只打印统计）；--apply 才写回。
"""
from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

DATA = Path(__file__).resolve().parents[2] / "docs" / "plans" \
    / "im-message-assistant" / "teaching-data"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default=str(DATA))
    ap.add_argument("--apply", action="store_true")
    args = ap.parse_args()

    msg_path = Path(args.data) / "messages.jsonl"
    rows = [json.loads(l) for l in msg_path.read_text().splitlines() if l.strip()]
    # 合成语料的元数据在数据集自身：timestamp（ISO 串）→ msgCreateTime(ms)、
    # sender_id → fromNickname（合成语料无真实昵称，用稳定发言人标识如实标注）
    import datetime as _dt
    filled = missing = 0
    out_rows = []
    for row in rows:
        new_row = dict(row)
        if not new_row.get("msgCreateTime"):
            ts = new_row.get("timestamp")
            if isinstance(ts, str) and ts:
                try:
                    new_row["msgCreateTime"] = int(_dt.datetime.fromisoformat(ts).timestamp() * 1000)
                except ValueError:
                    pass
        if not new_row.get("fromNickname") and new_row.get("sender_id"):
            new_row["fromNickname"] = str(new_row["sender_id"])
        if new_row != row:
            filled += 1
        if not new_row.get("msgCreateTime"):
            missing += 1
        out_rows.append(new_row)

    print(f"total={len(rows)} filled={filled} still_missing_time={missing}")
    if not args.apply:
        print("[dry-run] 加 --apply 写回（原文件自动备份 .bak）")
        return

    backup = msg_path.with_suffix(".jsonl.bak-20261007")
    shutil.copy2(msg_path, backup)
    tmp = msg_path.with_suffix(".jsonl.tmp")
    tmp.write_text("\n".join(json.dumps(r, ensure_ascii=False) for r in out_rows) + "\n")
    tmp.replace(msg_path)
    print(f"[apply] 已写回 {msg_path}（备份 {backup}）")


if __name__ == "__main__":
    main()
