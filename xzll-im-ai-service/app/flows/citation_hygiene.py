"""引用卫生后处理（REWORK round-3 收尾）。

模型产出文本中的 [msg:ID] 标注必须可回查：不在本次获准来源集合里的标注
（幻觉段落号、编造 ID）从正文剔除——与 citations 过滤同口径，避免 UI 展示
不可映射的引用。
（round-4：曾实现的"deadline 与来源消息同年"兜底已撤销——来源年份不能否定
原文明示的跨年期限，本地时区与 UTC 的跨年也会误判；错误年份属模型质量问题，
归判分与提示词迭代处理，不以错误启发式在实现层掩盖。）
均为纯函数，可独立测试。
"""

from __future__ import annotations

import re
from datetime import datetime

MSG_TAG = re.compile(r" ?\[msg:([^\]\s]+)\]")


def strip_unmapped_citations(text: str, source_ids: set[str]) -> tuple[str, list[str]]:
    """剔除正文中不在来源集合里的 [msg:ID] 标注（连同前导空格）。

    返回 (净化文本, 被剔除的 ID 列表)；来源集合命中原样保留。
    """
    removed: list[str] = []

    def _sub(m: re.Match[str]) -> str:
        mid = m.group(1)
        if mid in source_ids:
            return m.group(0)
        removed.append(mid)
        return ""

    cleaned = MSG_TAG.sub(_sub, text or "")
    # 剔除后可能留下多余空行/孤立冒号行，收拢排版
    cleaned = re.sub(r"\n{3,}", "\n\n", cleaned).strip()
    return cleaned, removed
