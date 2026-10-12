"""引用卫生后处理测试（round-3 收尾：Q06/Q16/Q23 段落编号引用 + Q14 错误年份的实现化兜底）。"""

from __future__ import annotations

from app.flows.citation_hygiene import strip_unmapped_citations

# ---------------------------------------------------------- 正文引用剔除


class TestStripUnmappedCitations:
    def test_mapped_citations_kept(self):
        text = "预算 120 [msg:out-03]，地点西门 [msg:out-04]。"
        cleaned, removed = strip_unmapped_citations(text, {"out-03", "out-04"})
        assert cleaned == text
        assert removed == []

    def test_paragraph_number_citations_removed(self):
        """Q06/Q16/Q23 的段落编号引用（不可映射）从正文剔除。"""
        text = ("## 已确认事项\n- 交付时间周五15点 [msg:1]\n- 分工已定 [msg:2]\n\n"
                "依据来自 [msg:work-03]。")
        cleaned, removed = strip_unmapped_citations(text, {"work-03"})
        assert "[msg:1]" not in cleaned and "[msg:2]" not in cleaned
        assert "[msg:work-03]" in cleaned
        assert removed == ["1", "2"]

    def test_empty_sources_strips_all(self):
        cleaned, removed = strip_unmapped_citations("无来源回答 [msg:999]", set())
        assert cleaned == "无来源回答"
        assert removed == ["999"]

    def test_layout_collapsed_after_removal(self):
        cleaned, _ = strip_unmapped_citations("A [msg:1]\n\n\nB [msg:2]\n", set())
        assert "\n\n\n" not in cleaned
        assert cleaned == "A\n\nB"
# ---------------------------------------------------------- round-4 撤销说明

# 年份兜底（normalize_deadline_year）已于 round-4 撤销：来源消息年份不能否定
# 原文明示的合法跨年期限（2026-12-31 约定 2027-01-02 交付是合法候选），
# 本地时区与 UTC 的跨年边界也会误判。错误年份属模型质量问题，归判分处理。
