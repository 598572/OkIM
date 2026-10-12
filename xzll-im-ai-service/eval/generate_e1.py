"""E1 生成对照：各检索方案的前 5 条获准消息生成答案（关闭工具补查）。

四方案在相同生成模型/提示词/阅读预算下生成——答案差异只反映检索差异。
判分走 E4 通道（run_e4.py 的 judge），本脚本只产出答案与引用。

用法：工作目录 xzll-im-ai-service/
  AI_CHAT_* 环境注入后：
  .venv/bin/python eval/generate_e1.py --top5 ../artifacts/.../top5-per-scheme.json \
      --out ../artifacts/.../generate-compare.jsonl
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

from app.adapters.chat import ChatMessage
from app.adapters.chat import OpenAICompatChatModel
from app.config import Settings

REPO = Path(__file__).resolve().parents[2]
DATA = REPO / "docs" / "plans" / "im-message-assistant" / "teaching-data"

SYSTEM = ("你是IM消息问答助手。只依据给出的消息原文回答，不添加没有依据的内容。"
          "引用依据时标注来源消息 ID，格式 [msg:ID]。没有依据就回答\"资料不足\"。")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--top5", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--limit", type=int, default=0, help="只跑前 N 题（0=全部）")
    args = ap.parse_args()

    settings = Settings()
    model = OpenAICompatChatModel(base_url=settings.chat_base_url,
                                  api_key=settings.chat_api_key,
                                  model=settings.chat_model)
    corpus = {m["id"]: m for m in
              (json.loads(l) for l in (DATA / "messages.jsonl").read_text().splitlines()
               if l.strip())}
    rows = json.loads(Path(args.top5).read_text())
    if args.limit:
        rows = rows[:args.limit]

    out = Path(args.out)
    with open(out, "w", encoding="utf-8") as f:
        for row in rows:
            for scheme, top5 in row["top5"].items():
                lines = [f"[{mid}] {corpus.get(mid, {}).get('text', '（缺失）')}"
                         for mid in top5]
                user = ("【可依据的消息原文】\n" + ("\n".join(lines) or "（无）")
                        + f"\n\n【问题】{row['query']}")
                try:
                    completion = model.complete(
                        [ChatMessage(role="system", content=SYSTEM),
                         ChatMessage(role="user", content=user)])
                    answer = completion.text or ""
                    usage = completion.usage.as_dict() if completion.usage else None
                except Exception as exc:
                    answer, usage = "", {"error": f"{type(exc).__name__}"}
                f.write(json.dumps({
                    "case_id": row["case_id"], "scheme": scheme,
                    "top5": top5, "answer": answer, "usage": usage,
                }, ensure_ascii=False) + "\n")
                f.flush()
            print(f"[gen] {row['case_id']} done", flush=True)


if __name__ == "__main__":
    main()
