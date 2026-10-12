#!/usr/bin/env python3
"""C1-100-B guard 核心离线测试（round3 语义；Python 标准库 unittest）。

round2 语义（保留）：边界 t=60/t=30 首次可触发；无效样本重置连续证明；冻结 required 集合租约。
round3 语义（job_2a967194c2b4）：
  1. 按 Sample.category 显式分发（disk/fingerprint/oom/running/...），真实 adapter 名称
     （200.disk.root、131.boot_id、200.pressure.identity 等）→ core 集成 fixture 覆盖；
  3. 满员后掉线：稳态结束边界未知也必须触发；边界已知且已过（drain/cleanup）不触发；
     非零采样耗时不使边界提前（样本按自身 ts 与边界比较，now 只用于新鲜度）；
  6. 重复/倒退时间戳不充当新周期好样本（同值新时间可有效）。
运行：python3 test_c1_guard_core.py -v
"""

import sys
import unittest

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from c1_guard_core import GuardConfig, GuardState, Sample, evaluate_cycle  # noqa: E402

CYCLE = 5.0


def s(name, ok, value, ts, cat):
    return Sample(name=name, ok=ok, value=value, ts=ts, category=cat)


class ThresholdCase(unittest.TestCase):
    def setUp(self):
        self.cfg = GuardConfig()
        self.st = GuardState(self.cfg, start_mono=0.0)

    def test_cpu_below_threshold_never_triggers(self):
        t = 0.0
        for _ in range(30):
            self.assertEqual(evaluate_cycle(self.st, self.cfg,
                                            [s("131.cpu", True, 89.9, t, "cpu")], t), [])
            t += CYCLE

    def test_cpu_continuous_60s_triggers_exactly_at_t60(self):
        t = 0.0
        for _ in range(14):
            triggers = evaluate_cycle(self.st, self.cfg, [s("131.cpu", True, 91.0, t, "cpu")], t)
            if t < 60.0:
                self.assertEqual([x for x in triggers if x.kind == "cpu_high"], [], f"t={t}")
            else:
                self.assertTrue(any(x.kind == "cpu_high" for x in triggers), f"t={t}")
                break
            t += CYCLE

    def test_cpu_recovery_resets_streak(self):
        t = 0.0
        for _ in range(6):
            evaluate_cycle(self.st, self.cfg, [s("131.cpu", True, 95.0, t, "cpu")], t)
            t += CYCLE
        evaluate_cycle(self.st, self.cfg, [s("131.cpu", True, 50.0, t, "cpu")], t)
        t += CYCLE
        for _ in range(7):
            triggers = evaluate_cycle(self.st, self.cfg, [s("131.cpu", True, 95.0, t, "cpu")], t)
            self.assertEqual([x for x in triggers if x.kind == "cpu_high"], [])
            t += CYCLE
        triggers = evaluate_cycle(self.st, self.cfg, [s("131.cpu", True, 95.0, t, "cpu")], t)
        self.assertEqual([x for x in triggers if x.kind == "cpu_high"], [])

    def test_invalid_sample_resets_continuity_proof(self):
        t = 0.0
        for _ in range(6):
            evaluate_cycle(self.st, self.cfg, [s("131.cpu", True, 95.0, t, "cpu")], t)
            t += CYCLE
        triggers = evaluate_cycle(self.st, self.cfg, [s("131.cpu", False, None, t, "cpu")], t)
        self.assertEqual([x for x in triggers if x.kind == "cpu_high"], [])
        t += CYCLE
        while t < 90.0:
            triggers = evaluate_cycle(self.st, self.cfg, [s("131.cpu", True, 95.0, t, "cpu")], t)
            self.assertEqual([x for x in triggers if x.kind == "cpu_high"], [], f"t={t}")
            t += CYCLE
        triggers = evaluate_cycle(self.st, self.cfg, [s("131.cpu", True, 95.0, t, "cpu")], t)  # t=90：55s
        self.assertEqual([x for x in triggers if x.kind == "cpu_high"], [])
        t += CYCLE
        triggers = evaluate_cycle(self.st, self.cfg, [s("131.cpu", True, 95.0, t, "cpu")], t)  # t=95：60s
        self.assertTrue(any(x.kind == "cpu_high" for x in triggers))

    def test_mem_continuous_30s_triggers_exactly_at_t30(self):
        t = 0.0
        for _ in range(9):
            triggers = evaluate_cycle(self.st, self.cfg, [s("131.mem", True, 9.0, t, "mem")], t)
            if t < 30.0:
                self.assertEqual([x for x in triggers if x.kind == "mem_low"], [], f"t={t}")
            else:
                self.assertTrue(any(x.kind == "mem_low" for x in triggers))
                return
            t += CYCLE

    def test_disk_immediate_by_category(self):
        triggers = evaluate_cycle(self.st, self.cfg, [s("200.disk.root", True, 14.0, 0.0, "disk")], 0.0)
        self.assertTrue(any(x.kind == "disk_low" for x in triggers))

    def test_stale_missing_while_stale(self):
        cfg = GuardConfig(required=("131.cpu",))
        st = GuardState(cfg, start_mono=0.0)
        evaluate_cycle(st, cfg, [s("131.cpu", True, 50.0, 0.0, "cpu")], 0.0)
        triggers = evaluate_cycle(st, cfg, [], 35.0)
        self.assertTrue(any(x.kind == "missing" and x.name == "131.cpu" for x in triggers))
        triggers = evaluate_cycle(st, cfg, [s("131.cpu", True, 50.0, -5.0, "cpu")], 40.0)
        self.assertTrue(any(x.kind == "missing" for x in triggers))
        triggers = evaluate_cycle(st, cfg, [s("131.cpu", True, 50.0, 40.0, "cpu")], 40.0)
        self.assertEqual([x for x in triggers if x.kind == "missing"], [])

    def test_fingerprint_oom_service_exit_immediate(self):
        st = GuardState(self.cfg, start_mono=0.0)
        st.fingerprints["131.im-connect.fingerprint"] = "abc"
        triggers = evaluate_cycle(st, self.cfg,
                                  [s("131.im-connect.fingerprint", True, "CHANGED", 0.0, "fingerprint")], 0.0)
        self.assertTrue(any(x.kind == "fingerprint" for x in triggers))
        triggers = evaluate_cycle(self.st, self.cfg, [s("132.im-business.oom", True, True, 0.0, "oom")], 0.0)
        self.assertTrue(any(x.kind == "oom" for x in triggers))
        triggers = evaluate_cycle(self.st, self.cfg, [s("131.im-auth.running", True, False, 0.0, "running")], 0.0)
        self.assertTrue(any(x.kind == "service_down" for x in triggers))

    def test_login_fail_handshake_fail_immediate(self):
        triggers = evaluate_cycle(self.st, self.cfg, [s("child.login_fail", True, 1, 0.0, "login_fail")], 0.0)
        self.assertTrue(any(x.kind == "client_login_fail" for x in triggers))
        triggers = evaluate_cycle(self.st, self.cfg, [s("child.handshake_fail", True, 1, 0.0, "handshake_fail")], 0.0)
        self.assertTrue(any(x.kind == "client_handshake_fail" for x in triggers))


class LeaseCase(unittest.TestCase):
    def cfg_with_required(self):
        return GuardConfig(required=("A", "B"))

    def test_renew_only_when_all_required_currently_valid(self):
        cfg = self.cfg_with_required()
        st = GuardState(cfg, start_mono=0.0)
        self.assertEqual(evaluate_cycle(st, cfg,
                                        [s("A", True, 1, 0.0, "cpu"), s("B", True, 2, 0.0, "mem")], 0.0), [])
        self.assertTrue(st.all_required_good)

    def test_only_a_never_renews(self):
        cfg = self.cfg_with_required()
        st = GuardState(cfg, start_mono=0.0)
        evaluate_cycle(st, cfg, [s("A", True, 1, 0.0, "cpu")], 0.0)
        self.assertFalse(st.all_required_good)

    def test_b_never_appeared_blocks_renew_and_counts_missing(self):
        cfg = self.cfg_with_required()
        st = GuardState(cfg, start_mono=0.0)
        triggers = []
        for t in (5.0, 10.0, 15.0, 20.0, 25.0, 30.0, 35.0):
            triggers = evaluate_cycle(st, cfg, [s("A", True, 1, t, "cpu")], t)
        self.assertTrue(any(x.kind == "missing" and x.name == "B" for x in triggers))
        self.assertFalse(st.all_required_good)

    def test_b_expired_blocks_renew(self):
        cfg = self.cfg_with_required()
        st = GuardState(cfg, start_mono=0.0)
        evaluate_cycle(st, cfg, [s("A", True, 1, 0.0, "cpu"), s("B", True, 2, 0.0, "mem")], 0.0)
        triggers = evaluate_cycle(st, cfg, [s("A", True, 1, 35.0, "cpu")], 35.0)
        self.assertTrue(any(x.kind == "missing" and x.name == "B" for x in triggers))
        self.assertFalse(st.all_required_good)

    def test_b_invalid_blocks_renew(self):
        cfg = self.cfg_with_required()
        st = GuardState(cfg, start_mono=0.0)
        evaluate_cycle(st, cfg, [s("A", True, 1, 0.0, "cpu"), s("B", True, 2, 0.0, "mem")], 0.0)
        evaluate_cycle(st, cfg, [s("A", True, 1, 5.0, "cpu"), s("B", False, None, 5.0, "mem")], 5.0)
        self.assertFalse(st.all_required_good)

    def test_extra_samples_do_not_substitute_required(self):
        cfg = self.cfg_with_required()
        st = GuardState(cfg, start_mono=0.0)
        evaluate_cycle(st, cfg, [s("C", True, 1, 0.0, "cpu"), s("D", True, 2, 0.0, "mem")], 0.0)
        self.assertFalse(st.all_required_good)


class AdapterIntegrationCase(unittest.TestCase):
    """round3 第1点：真实 adapter 名称+category → core 的集成 fixture。"""

    NAMES = [
        ("131.cpu", "cpu"), ("132.cpu", "cpu"), ("200.cpu", "cpu"),
        ("131.mem", "mem"), ("131.disk.root", "disk"), ("200.disk.home_xzll", "disk"),
        ("131.boot_id", "fingerprint"), ("200.boot_id", "fingerprint"),
        ("131.im-connect.fingerprint", "fingerprint"), ("131.im-connect.oom", "oom"),
        ("131.im-connect.running", "running"), ("132.im-business.oom", "oom"),
        ("131.im-auth.running", "running"), ("101.nginx.fingerprint", "fingerprint"),
        ("101.nginx.running", "running"), ("200.pressure.identity", "fingerprint"),
        ("child.online", "online"), ("child.login_fail", "login_fail"),
        ("child.handshake_fail", "handshake_fail"),
    ]

    def test_disk_real_adapter_name_triggers(self):
        cfg = GuardConfig()
        st = GuardState(cfg, start_mono=0.0)
        triggers = evaluate_cycle(st, cfg, [s("200.disk.root", True, 14.9, 0.0, "disk")], 0.0)
        self.assertTrue(any(t.kind == "disk_low" and t.name == "200.disk.root" for t in triggers),
                        "真实磁盘观测名 200.disk.root 必须触发")

    def test_boot_id_and_pressure_identity_fingerprint_changes(self):
        cfg = GuardConfig()
        st = GuardState(cfg, start_mono=0.0)
        base = [s("131.boot_id", True, "boot-aaa", 0.0, "fingerprint"),
                s("200.pressure.identity", True, "5000:1788790608.0", 0.0, "fingerprint")]
        self.assertEqual(evaluate_cycle(st, cfg, base, 0.0), [])
        changed = [s("131.boot_id", True, "boot-bbb", 5.0, "fingerprint"),
                   s("200.pressure.identity", True, "6000:1788790999.0", 5.0, "fingerprint")]
        triggers = evaluate_cycle(st, cfg, changed, 5.0)
        self.assertTrue(any(t.kind == "fingerprint" and t.name == "131.boot_id" for t in triggers))
        self.assertTrue(any(t.kind == "fingerprint" and t.name == "200.pressure.identity" for t in triggers))


class OnlineWindowCase(unittest.TestCase):
    def test_drop_before_first_window_triggers_when_boundary_unknown(self):
        cfg = GuardConfig()
        st = GuardState(cfg, start_mono=0.0)  # steady_end 未知（首窗未到）
        evaluate_cycle(st, cfg, [s("child.online", True, 100, 10.0, "online")], 10.0)
        triggers = evaluate_cycle(st, cfg, [s("child.online", True, 99, 15.0, "online")], 15.0)
        self.assertTrue(any(t.kind == "online_drop" for t in triggers),
                        "满员后掉线且边界未知必须触发（首窗到达前）")

    def test_boundary_with_sampling_delay_not_shifted_early(self):
        cfg = GuardConfig()
        st = GuardState(cfg, start_mono=0.0)
        st.steady_end_mono = 400.0  # 由真实 load_start+360s 按同一时钟映射设置
        evaluate_cycle(st, cfg, [s("child.online", True, 100, 50.0, "online")], 50.0)
        # 本轮采样开始 t=395、完成 now=400.5；样本 ts=397（自身时间）≤400 → 触发
        triggers = evaluate_cycle(st, cfg, [s("child.online", True, 99, 397.0, "online")], 400.5)
        self.assertTrue(any(t.kind == "online_drop" for t in triggers))
        # ts=401 已过边界 → drain/cleanup 正常收尾，不触发
        triggers = evaluate_cycle(st, cfg, [s("child.online", True, 99, 401.0, "online")], 401.5)
        self.assertEqual([t for t in triggers if t.kind == "online_drop"], [])

    def test_after_boundary_zero_online_not_triggered(self):
        cfg = GuardConfig()
        st = GuardState(cfg, start_mono=0.0)
        st.online_full_since = 100.0
        st.steady_end_mono = 500.0
        triggers = evaluate_cycle(st, cfg, [s("child.online", True, 0, 600.0, "online")], 600.0)
        self.assertEqual([t for t in triggers if t.kind == "online_drop"], [])


class FreshnessCase(unittest.TestCase):
    def test_duplicate_backwards_ts_not_new_evidence(self):
        cfg = GuardConfig(required=("A",))
        st = GuardState(cfg, start_mono=0.0)
        evaluate_cycle(st, cfg, [s("A", True, 1, 10.0, "cpu")], 10.0)
        # 重复旧时间戳：now=41 时缺失计时以 ts=10 为锚（41-10=31>30）
        triggers = evaluate_cycle(st, cfg, [s("A", True, 1, 10.0, "cpu")], 41.0)
        self.assertTrue(any(t.kind == "missing" for t in triggers))
        self.assertFalse(st.all_required_good)

    def test_same_value_new_ts_is_valid(self):
        cfg = GuardConfig(required=("A",))
        st = GuardState(cfg, start_mono=0.0)
        evaluate_cycle(st, cfg, [s("A", True, 1, 10.0, "cpu")], 10.0)
        triggers = evaluate_cycle(st, cfg, [s("A", True, 1, 40.0, "cpu")], 40.0)
        self.assertEqual([t for t in triggers if t.kind == "missing"], [])
        self.assertTrue(st.all_required_good)

    def test_backwards_ts_rejected(self):
        cfg = GuardConfig(required=("A",))
        st = GuardState(cfg, start_mono=0.0)
        evaluate_cycle(st, cfg, [s("A", True, 1, 30.0, "cpu")], 30.0)
        # 倒退时间戳 ts=20 不刷新（40-20≤30 但它不是前进样本）——锚点仍 30
        evaluate_cycle(st, cfg, [s("A", True, 1, 20.0, "cpu")], 40.0)
        self.assertEqual(st.last_ts["A"], 30.0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
