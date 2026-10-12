"""R0-4：评测工件一致性门禁测试。

核心回归 = round-4 实际事故：逐题标签展开 24/3/3=30，手写汇总 23/3/3=29。
门禁下汇总必须由逐题数据生成，手写第二套计数与生成结果不一致即可暴露。
"""

from __future__ import annotations

import json
from pathlib import Path

import pytest

from eval.judgment_gate import (
    FROZEN_FULL30,
    GateError,
    format_summary_md,
    gate,
    load_judgments,
)

R4_ITEMS = Path(__file__).resolve().parents[2] / (
    "artifacts/im-message-assistant/CH12-ENHANCE/round-1/evaluation/judgment-r4-items.jsonl")


def _mk(qid, verdict, completeness="complete"):
    return {"case_id": qid, "verdict": verdict, "usage": {"completeness": completeness}}


def _thirty(**overrides):
    """默认 24P/3Pa/3F 的 30 题（与 r4 终判一致），可逐题覆盖。"""
    verdicts = {f"Q{i:02d}": "PASS" for i in range(1, 31)}
    for q in ("Q01", "Q19", "Q27"):
        verdicts[q] = "PARTIAL"
    for q in ("Q07", "Q14", "Q24"):
        verdicts[q] = "FAIL"
    verdicts.update(overrides)
    usage = {q: "complete" for q in verdicts}
    for q in ("Q09", "Q21", "Q26"):
        usage[q] = "partial"
    usage["Q28"] = "unknown"
    usage["Q29"] = None
    usage["Q30"] = None
    return [_mk(q, v, usage[q]) for q, v in verdicts.items()]


class TestGate:
    def test_thirty_valid_items_pass(self):
        report = gate(_thirty())
        assert report.total == 30
        assert report.counts["PASS"] == 24
        assert report.counts["PARTIAL"] == 3
        assert report.counts["FAIL"] == 3
        assert report.partial_list == ["Q01", "Q19", "Q27"]
        assert report.fail_list == ["Q07", "Q14", "Q24"]

    def test_summary_generated_not_handwritten(self):
        """round-4 事故模式：手写 23/3/3 与逐题生成结果不符即暴露。"""
        text = format_summary_md(gate(_thirty()))
        assert "PASS 24 / PARTIAL 3 / FAIL 3" in text
        assert "PASS 23" not in text
        assert "合计 30" in text

    def test_duplicate_qid_rejected(self):
        items = _thirty()
        items.append(_mk("Q01", "PASS"))
        with pytest.raises(GateError, match="题号重复"):
            gate(items)

    def test_missing_qid_rejected(self):
        items = [it for it in _thirty() if it["case_id"] != "Q30"]  # 29 题
        with pytest.raises(GateError, match="题数 29"):
            gate(items)

    def test_extra_qid_rejected(self):
        items = _thirty()
        items[0] = _mk("Q31", "PASS")
        # 替换既缺 Q01 又混入 Q31，门禁按"缺题"先拒（任一不一致都拒绝发布）
        with pytest.raises(GateError, match="缺题|混入"):
            gate(items)

    def test_invalid_enum_rejected(self):
        items = _thirty(**{"Q05": "pass（手滑小写）"})
        with pytest.raises(GateError, match="枚举非法"):
            gate(items)

    def test_usage_total_consistent(self):
        report = gate(_thirty())
        assert sum(report.usage.values()) == 30
        assert report.usage == {"complete": 24, "partial": 3, "unknown": 1, "无值": 2}

    def test_not_judged_not_counted_as_fail(self):
        """执行错误/未判定单列，不并入失败，也不按零失败处理。"""
        report = gate(_thirty(**{"Q10": "NOT_JUDGED"}))
        assert report.counts["NOT_JUDGED"] == 1
        assert report.counts["FAIL"] == 3
        assert report.not_judged_list == ["Q10"]

    def test_subset_batch_uses_frozen_subset(self):
        """E1 检索子集等非 30 题批次按各自冻结清单校验，不强制凑足 30。"""
        items = [_mk("S01", "PASS"), _mk("S02", "FAIL")]
        report = gate(items, frozen_set={"S01", "S02"})
        assert report.total == 2


class TestR4RealItems:
    @pytest.mark.skipif(not R4_ITEMS.exists(), reason="r4 逐题终判工件尚未落盘")
    def test_real_r4_items_gate_and_match_frozen(self):
        items = load_judgments(R4_ITEMS)
        report = gate(items)
        assert report.total == 30
        assert len({it["case_id"] for it in items}) == 30
        # r4 最终裁决（Q02→PASS、Q27→PARTIAL 后）：24/3/3
        assert format_summary_md(report).startswith("- **PASS 24 / PARTIAL 3 / FAIL 3**")

    @pytest.mark.skipif(not R4_ITEMS.exists(), reason="r4 逐题终判工件尚未落盘")
    def test_real_items_fields_complete(self):
        for it in load_judgments(R4_ITEMS):
            assert it.get("reason"), f"{it['case_id']} 缺判定理由"
