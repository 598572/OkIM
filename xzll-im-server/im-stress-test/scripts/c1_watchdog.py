#!/usr/bin/env python3
"""C1-100-B：200 侧本轮专属 30 秒租约看门（round2 修正语义下的最小实现）。

- 控制端 guard 仅当"本轮全部必需采样成功"时 touch 租约文件；
- 本进程用【自身单调时钟】测量租约：距上次续租（文件 mtime 变化）>30s →
  仅调用现有 stop-pressure.sh 的准确 runId/resultsDir（身份拒绝不升级、不重试）；
- 有界：--max-age 硬上限；child（pressure.pid 消失）且（租约移除或已触发停止）→
  正常收尾并清理自己登记的身份文件；
- 200 侧 maxRun600 硬时限由 Go 自身保留，看门只是 30 秒观测失联保护。
只用 Python 标准库；无常驻服务。
"""

import argparse
import json
import os
import subprocess
import sys
import time


def child_gone(root: str, run_id: str) -> bool:
    """child 进程身份文件（pressure.pid）存在即视为在运行；不存在=未启动或已退出。"""
    return not os.path.exists(os.path.join(root, "runs", run_id, "pressure.pid"))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--run-id", required=True)
    ap.add_argument("--root", required=True, help="D 发布根（含 scripts/run-pressure.sh）")
    ap.add_argument("--lease-file", required=True)
    ap.add_argument("--identity-file", required=True, help="本看门身份登记文件")
    ap.add_argument("--lease-grace", type=float, default=30.0)
    ap.add_argument("--max-age", type=float, default=720.0)
    args = ap.parse_args()

    start_mono = time.monotonic()
    with open(args.identity_file, "w") as f:
        json.dump({
            "role": "c1-watchdog", "pid": os.getpid(), "runId": args.run_id,
            "root": args.root, "lease": args.lease_file,
            "startedAtEpoch": time.time(), "leaseGraceS": args.lease_grace,
            "maxAgeS": args.max_age,
        }, f, indent=1)
    log = open(args.identity_file + ".log", "a", buffering=1)

    def logf(msg: str) -> None:
        log.write(f"{time.time():.3f} {msg}\n")

    logf(f"start run_id={args.run_id} pid={os.getpid()}")
    last_mtime = None
    last_renew_mono = start_mono  # 启动即计租约起点：控制端 30s 内不续即停
    stopped = False
    try:
        while True:
            now = time.monotonic()
            if now - start_mono > args.max_age:
                logf(f"max-age {args.max_age}s 到达，看门退出（Go maxRun600 硬时限独立存在）")
                break
            try:
                m = os.stat(args.lease_file).st_mtime
                if m != last_mtime:
                    last_mtime = m
                    last_renew_mono = time.monotonic()
                    logf("lease renewed")
            except FileNotFoundError:
                pass  # 租约文件尚未创建/已被控制端收尾移除

            if not stopped and (time.monotonic() - last_renew_mono) > args.lease_grace:
                logf(f"LEASE EXPIRED >{args.lease_grace:.0f}s → stop-pressure 准确 runId={args.run_id}")
                try:
                    r = subprocess.run(
                        ["bash", os.path.join(args.root, "scripts", "stop-pressure.sh"),
                         "--run-id", args.run_id, "--results-dir", os.path.join(args.root, "runs")],
                        capture_output=True, text=True, timeout=90)
                    logf(f"stop-pressure exit={r.returncode} out={r.stdout.strip()!r} err={r.stderr.strip()!r}")
                except Exception as e:  # 看门自身异常也要留痕
                    logf(f"stop-pressure invocation error: {e!r}")
                stopped = True  # 不重试、不升级全局 kill

            if child_gone(args.root, args.run_id) and (stopped or not os.path.exists(args.lease_file)):
                logf("child 身份文件消失且（已停止或租约已移除）→ 看门正常退出")
                break
            time.sleep(2.0)
    finally:
        logf("exit")
        log.close()
        try:
            os.remove(args.identity_file)
        except OSError:
            pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
