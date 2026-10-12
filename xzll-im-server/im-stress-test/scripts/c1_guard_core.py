#!/usr/bin/env python3
"""C1-100-B guard 核心逻辑（纯函数/纯状态；无网络与 SSH 依赖，可离线单测）。

实现说明见各 eval 函数；阈值语义以任务卡为准：
  - CPU>90% 连续 60s、可用内存<10% 连续 30s（无效样本不证明连续，也不重置已证跨度）；
  - 磁盘剩余<15%、启动指纹变化、服务退出、OOM、login_fail/handshake_fail 立即触发；
  - 任一必需观测 >30s 无有效新样本触发（按样本时间戳判定，旧样本不复用）；
  - 租约仅当"本轮全部必需采样成功且无触发"时续。
"""

from dataclasses import dataclass, field
from typing import List, Optional


@dataclass
class Sample:
    name: str
    ok: bool
    value: object
    ts: float  # 单调时钟（guard 进程内 time.monotonic()）
    category: str = ""  # 显式类别：cpu/mem/disk/fingerprint/oom/running/login_fail/handshake_fail/online


@dataclass
class Trigger:
    kind: str
    name: str
    detail: str


@dataclass
class GuardConfig:
    cpu_high_pct: float = 90.0
    cpu_window_s: float = 60.0
    mem_low_pct: float = 10.0
    mem_window_s: float = 30.0
    disk_min_pct: float = 15.0
    stale_s: float = 30.0
    online_required: int = 100
    # 预先冻结的必需观测名集合（round2 第3点）：租约只依据该集合判定，
    # 不依据本轮恰好返回的样本或历史曾见集合。
    required: tuple = ()


@dataclass
class _Cont:
    """连续坏样本跨度：仅相邻的有效坏样本累积证据；任何无效样本重置（round2 第2点：
    不把断点两边相加成连续）。首个高样本自 ts 起算，不预支采样间隔。"""

    first_bad: Optional[float] = None
    last_bad: Optional[float] = None

    def feed(self, ok: bool, bad: bool, ts: float, window: float) -> bool:
        if not ok:
            self.first_bad = self.last_bad = None  # 无效样本破坏连续证明
            return False
        if bad:
            if self.first_bad is None or self.last_bad is None or ts - self.last_bad > window:
                # 首个坏样本，或与上一坏样本间隔异常（漏采）→ 重新起算
                self.first_bad = ts
            self.last_bad = ts
            return (self.last_bad - self.first_bad) >= window
        self.first_bad = self.last_bad = None  # 有效好样本重置
        return False

    def invalidate(self) -> None:
        """本周期该观测缺失/过期：连续证明被破坏。"""
        self.first_bad = self.last_bad = None


@dataclass
class GuardState:
    cfg: GuardConfig
    cont: dict = field(default_factory=dict)
    last_good: dict = field(default_factory=dict)
    missing_reported: set = field(default_factory=set)
    fingerprints: dict = field(default_factory=dict)  # 观测名 -> 首次有效基线值
    cycle_good: set = field(default_factory=set)  # 本轮拿到有效样本的必需观测（round2 第3点）
    last_ts: dict = field(default_factory=dict)  # 各观测最近一次计入证据的样本 ts（拒绝重复/倒退）
    start_mono: Optional[float] = None  # 观测窗口起点（首个周期时刻）
    online_full_since: Optional[float] = None
    steady_end_mono: Optional[float] = None
    all_required_good: bool = False


def _cont(state: GuardState, name: str) -> _Cont:
    return state.cont.setdefault(name, _Cont())


def evaluate_cycle(state: GuardState, cfg: GuardConfig, samples: List[Sample], now: float) -> List[Trigger]:
    """以本轮样本（含空）推进状态并返回触发列表。now=单调时钟。

    语义（round2 修正）：
      - 只有必需集合内的观测参与缺失计时；从未出现的必需项自 state.start_mono 起算；
        缺失持续期间每个周期都报告（旧样本时间戳不刷新缺失计时）。
      - 任一无效/过期/缺失样本重置对应 cpu/mem 指标的连续证明（不把断点两侧相加）。
      - 指纹观测以首次有效值为基线，变化即触发。
      - 租约（all_required_good）仅当冻结 required 集合内全部观测当前有效且本轮无触发。
    """
    triggers: List[Trigger] = []
    by_name: dict = {}
    for sm in samples:
        by_name.setdefault(sm.name, []).append(sm)

    def newest_valid(name: str):
        """最新"有效且足够新且时间戳前进"的样本；过期/重复/倒退时间戳不充当新证据。"""
        prev_ts = state.last_ts.get(name)
        sms = [x for x in by_name.get(name, [])
               if x.ok and (prev_ts is None or x.ts > prev_ts)]
        if not sms:
            return None
        newest = max(sms, key=lambda x: x.ts)
        if (now - newest.ts) > cfg.stale_s:
            return None
        return newest

    # —— 必需集合缺失计时（round2 第3点：观察起点=窗口起点或上次有效样本） ——
    state.cycle_good = set()
    for name in cfg.required:
        nv = newest_valid(name)
        if nv is not None:
            state.last_good[name] = nv.ts
            state.last_ts[name] = nv.ts
            state.cycle_good.add(name)
            continue
        anchor = state.last_good.get(name, state.start_mono)
        if anchor is not None and (now - anchor) > cfg.stale_s:
            if state.start_mono is None:
                continue
            triggers.append(Trigger("missing", name,
                                    f"超过 {cfg.stale_s:.0f}s 无有效新样本（锚点偏移 {now - anchor:.1f}s）"))

    # —— 逐观测即时触发与持续阈值（round3：按显式 category 分发，不按名称后缀） ——
    for name, sms in by_name.items():
        nv = newest_valid(name)
        if nv is None:
            # 无效/过期/时间戳未前进：破坏该指标连续证明（若在跟踪）
            if name in state.cont:
                state.cont[name].invalidate()
            continue
        cat = nv.category
        if cat == "fingerprint":
            base = state.fingerprints.setdefault(name, nv.value)
            if nv.value != base:
                triggers.append(Trigger("fingerprint", name,
                                        f"启动指纹变化（基线 {base} → 当前 {nv.value}）"))
            continue
        if cat == "oom" and nv.value:
            triggers.append(Trigger("oom", name, "容器/服务 OOM 状态为真（直接事件/状态，非推断）"))
        if cat == "running" and nv.value is False:
            triggers.append(Trigger("service_down", name, "服务退出/非 Running"))
        if cat == "disk" and nv.value is not None and nv.value < cfg.disk_min_pct:
            triggers.append(Trigger("disk_low", name,
                                    f"磁盘剩余 {nv.value}% < {cfg.disk_min_pct}%"))
        if cat == "cpu":
            bad = nv.value is not None and nv.value > cfg.cpu_high_pct
            if _cont(state, name).feed(True, bad, nv.ts, cfg.cpu_window_s):
                triggers.append(Trigger("cpu_high", name,
                                        f"CPU {nv.value}% 连续 ≥{cfg.cpu_window_s:.0f}s（>{cfg.cpu_high_pct}%）"))
        if cat == "mem":
            bad = nv.value is not None and nv.value < cfg.mem_low_pct
            if _cont(state, name).feed(True, bad, nv.ts, cfg.mem_window_s):
                triggers.append(Trigger("mem_low", name,
                                        f"可用内存 {nv.value}% 连续 ≥{cfg.mem_window_s:.0f}s（<{cfg.mem_low_pct}%）"))
        if cat in ("login_fail", "handshake_fail") and isinstance(nv.value, (int, float)) and nv.value > 0:
            triggers.append(Trigger("client_" + cat, name, f"{cat}={int(nv.value)}"))

    # —— 过期/缺失的 cpu/mem 观测重置其连续证明（round2 第2点） ——
    for name in list(state.cont.keys()):
        if newest_valid(name) is None:
            state.cont[name].invalidate()

    # —— 在线规则（round3 第3点）：满员后、结束边界未知或未到时掉线即触发；
    # 边界已知且已过（drain/cleanup 正常收尾）不触发。 ——
    on = newest_valid("child.online")
    if on is not None and isinstance(on.value, (int, float)):
        v = int(on.value)
        if v >= cfg.online_required and state.online_full_since is None:
            state.online_full_since = on.ts
        if (
            state.online_full_since is not None
            and v < cfg.online_required
            and on.ts >= state.online_full_since
        ):
            if state.steady_end_mono is None:
                triggers.append(Trigger("online_drop", "child.online",
                                        f"在线 {v} < {cfg.online_required}（满员后、保持窗结束边界未知——首个窗口尚未到达）"))
            elif on.ts <= state.steady_end_mono:
                triggers.append(Trigger("online_drop", "child.online",
                                        f"在线 {v} < {cfg.online_required}（满员后、稳态计划结束前）"))

    # —— 租约：仅当本轮冻结 required 集合内全部观测都拿到有效样本且无触发 ——
    # （本轮任一必需观测无效/缺失即不续租；30s 缺失计时的停止触发独立存在）
    state.all_required_good = (
        bool(cfg.required)
        and set(cfg.required) <= state.cycle_good
        and not triggers
    )
    return triggers
