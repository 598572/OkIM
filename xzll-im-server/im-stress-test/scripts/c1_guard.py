#!/usr/bin/env python3
"""C1-100-B：控制端 guard（Mac 经既有 SSH 免密调度四台；固定场景，非通用框架）。

子命令：
  baseline --out DIR --run-id ID   冻结基线：主机/容器/nginx 指纹、boot_id、磁盘挂载、CSV hash
  run     ...                      5s 周期并发采样 → c1_guard_core 判定 → 全好续租（touch 200 租约）；
                                   触发先落盘原因/样本再仅调 stop-pressure 准确 runId；
                                   正常结束做收尾核验并移除租约（200 看门随之退出）。
必需集合分两相冻结：pre-start（仅主机与服务）与 full（child 指标就绪后切换，≤30s 期限）。
只用 Python 标准库 + 系统 ssh（ControlMaster 仅本机套接字复用，不改远端配置）。
"""

import argparse
import concurrent.futures
import json
import os
import subprocess
import sys
import time
from datetime import datetime, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from c1_guard_core import GuardConfig, GuardState, Sample, evaluate_cycle  # noqa: E402

H = {"131": "root@192.168.1.131", "132": "root@192.168.1.132",
     "101": "root@192.168.1.101", "200": "xzll@192.168.1.200"}
CONTAINERS = {"131": ["im-connect", "im-business", "im-auth"], "132": ["im-connect", "im-business"]}
DISK_MOUNTS = {"131": ["/"], "132": ["/"], "101": ["/"], "200": ["/", "/home/xzll"]}
NGINX = "im-gateway"
DOCKER_FMT = "{{.ID}}|{{.StartedAt}}|{{.RestartCount}}|{{.Running}}|{{.OOMKilled}}"

SSH_BASE = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ControlMaster=auto", "-o", "ControlPersist=60s",
            "-o", "ControlPath=/tmp/c1-guard-ssh-%r@%h:%p"]


def ssh(target: str, cmd: str, timeout: float = 8.0):
    """返回 Sample 三元组用 (ok, stdout)；非零/超时=本轮该观测无效。"""
    try:
        r = subprocess.run(SSH_BASE + [target, cmd], capture_output=True, text=True, timeout=timeout)
        if r.returncode == 0:
            return True, r.stdout
        return False, (r.stderr or r.stdout).strip()[:200]
    except Exception as e:  # 超时等
        return False, repr(e)[:200]


class Probe:
    def __init__(self, cfg: dict):
        self.cfg = cfg  # run_id / root(200 D 根) / csv(200 路径) 等
        self.prev_cpu = {}

    # ---- 单观测 SSH 采样（全部只读） ----

    def s_cpu(self, host: str, ts: float) -> Sample:
        name = f"{host}.cpu"
        ok, out = ssh(H[host], "awk 'NR==1{print $2,$3,$4,$5,$6,$7,$8,$9,$10}' /proc/stat", 8.0)
        if not ok:
            return Sample(name, False, out, ts)
        vals = [int(x) for x in out.split()]
        total, idle = sum(vals), vals[3] + vals[4]
        prev = self.prev_cpu.get(host)
        self.prev_cpu[host] = (total, idle)
        if not prev:
            return Sample(name, False, "first-cycle-no-delta", ts)  # 首轮无差值证据
        dt, di = total - prev[0], idle - prev[1]
        if dt <= 0:
            return Sample(name, False, "non-monotonic", ts)
        return Sample(name, True, round(100.0 * (dt - di) / dt, 1), ts)

    def s_mem(self, host: str, ts: float) -> Sample:
        ok, out = ssh(H[host], "awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{print t, a}' /proc/meminfo", 8.0)
        if not ok:
            return Sample(f"{host}.mem", False, out, ts)
        try:
            t, a = (int(x) for x in out.split())
            return Sample(f"{host}.mem", True, round(100.0 * a / t, 1), ts)
        except ValueError:
            return Sample(f"{host}.mem", False, out, ts)

    def s_disk(self, host: str, mount: str, ts: float) -> Sample:
        tag = mount.strip("/").replace("/", "_") or "root"
        name = f"{host}.disk.{tag}"
        ok, out = ssh(H[host], f"df -Pk {mount} | tail -1 | awk '{{print $4, $2}}'", 8.0)
        if not ok:
            return Sample(name, False, out, ts)
        try:
            avail, total = (int(x) for x in out.split())
            pct = round(100.0 * avail / total, 1) if total > 0 else None
            return Sample(name, True, pct, ts)
        except ValueError:
            return Sample(name, False, out, ts)

    def s_boot(self, host: str, ts: float) -> Sample:
        ok, out = ssh(H[host], "cat /proc/sys/kernel/random/boot_id", 8.0)
        return Sample(f"{host}.boot_id", ok, out.strip() if ok else out, ts)

    def s_container(self, host: str, svc: str, ts: float) -> list:
        ok, out = ssh(H[host], f"docker inspect --format '{DOCKER_FMT}' {svc} 2>/dev/null || echo MISSING", 10.0)
        if not ok or out.strip() == "MISSING" or "|" not in out:
            return [Sample(f"{host}.{svc}.fingerprint", ok, out.strip(), ts),
                    Sample(f"{host}.{svc}.oom", ok, False, ts),
                    Sample(f"{host}.{svc}.running", ok, False, ts)]
        cid, started, restarts, running, oom = (p.strip() for p in out.strip().split("|"))
        return [Sample(f"{host}.{svc}.fingerprint", True, f"{cid}:{started}:{restarts}", ts),
                Sample(f"{host}.{svc}.oom", True, oom.lower() == "true", ts),
                Sample(f"{host}.{svc}.running", True, running.lower() == "true", ts)]

    def s_nginx(self, ts: float) -> list:
        ok, out = ssh(H["101"],
                      f"docker inspect --format '{DOCKER_FMT}' {NGINX} 2>/dev/null || echo MISSING; "
                      f"docker exec {NGINX} sh -c 'pidof nginx || ps -eo comm | grep -mx1 nginx' 2>/dev/null || echo NOPID",
                      10.0)
        if not ok:
            return [Sample("101.nginx.fingerprint", False, out, ts), Sample("101.nginx.running", False, False, ts)]
        lines = out.strip().splitlines()
        inspect = lines[0] if lines else "MISSING"
        master = lines[1] if len(lines) > 1 else "NOPID"
        if inspect == "MISSING":
            return [Sample("101.nginx.fingerprint", True, "MISSING", ts), Sample("101.nginx.running", True, False, ts)]
        running = master not in ("NOPID", "")
        return [Sample("101.nginx.fingerprint", True, f"{inspect}:{master}", ts),
                Sample("101.nginx.running", True, running, ts)]

    def s_pressure(self, ts: float) -> list:
        """child 指标/身份/在线/FD/流量（一次 SSH）。"""
        run_id, root = self.cfg["run_id"], self.cfg["root200"]
        cmd = ("curl -sm3 http://127.0.0.1:19000/metrics | "
               "grep -E '^(stress_connections_active|process_start_time_seconds|process_open_fds) ' ; "
               f"cat {root}/runs/{run_id}/pressure.pid 2>/dev/null || echo NOPID ; "
               "awk 'NR>2 && $1 ~ /^(eth0|ens|enp)/ {gsub(\":\",\"\",$1); print $1, $2, $10}' /proc/net/dev")
        ok, out = ssh(H["200"], cmd, 10.0)
        samples = []
        ident = online = fds = None
        traffic = []
        pidline = ""
        if ok:
            for line in out.splitlines():
                if line.startswith("stress_connections_active"):
                    try:
                        online = float(line.split()[1])
                    except (IndexError, ValueError):
                        pass
                elif line.startswith("process_start_time_seconds"):
                    ident = line.split()[1]
                elif line.startswith("process_open_fds"):
                    try:
                        fds = int(float(line.split()[1]))
                    except (IndexError, ValueError):
                        pass
                elif line.strip() == "NOPID":
                    pidline = "NOPID"
                elif line.strip().isdigit() and not pidline:
                    pidline = line.strip()  # pressure.pid 首行=child PID
                elif line.strip() and " " in line:
                    traffic.append(line.strip())
        identity_ok = ok and ident is not None and pidline not in ("", "NOPID")
        # 身份：child PID 与其 process_start_time 组成指纹（首个有效值为基线）
        samples.append(Sample("200.pressure.identity", identity_ok,
                              f"{pidline}:{ident}" if identity_ok else (out.strip()[:120] if ok else "ssh-fail"), ts))
        if online is not None:
            samples.append(Sample("child.online", True, int(online), ts))
        else:
            samples.append(Sample("child.online", False, "no-metric", ts))
        if fds is not None:
            samples.append(Sample("200.pressure.fds", True, fds, ts))  # 仅记录
        return samples

    def s_event_counts(self, ts: float) -> list:
        run_id, root = self.cfg["run_id"], self.cfg["root200"]
        ev = f"{root}/runs/{run_id}/events/events-0.jsonl"
        cmd = (f"f={ev}; if [ -f $f ]; then "
               f"lf=$(grep -c '\"d\":\"login_fail\"' $f || true); "
               f"hf=$(grep -c '\"d\":\"handshake_fail\"' $f || true); echo $lf $hf; else echo NOFILE; fi")
        ok, out = ssh(H["200"], cmd, 8.0)
        if ok and out.strip() == "NOFILE":
            return [Sample("child.login_fail", False, "events-missing", ts),
                    Sample("child.handshake_fail", False, "events-missing", ts)]
        if not ok:
            return [Sample("child.login_fail", False, out, ts),
                    Sample("child.handshake_fail", False, out, ts)]
        try:
            lf, hf = (int(x) for x in out.split())
            return [Sample("child.login_fail", True, lf, ts), Sample("child.handshake_fail", True, hf, ts)]
        except ValueError:
            return [Sample("child.login_fail", False, out, ts),
                    Sample("child.handshake_fail", False, out, ts)]


def build_samples(probe: Probe, now: float) -> list:
    tasks = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
        futs = {}
        for host in ("131", "132", "101", "200"):
            futs[ex.submit(probe.s_cpu, host, now)] = None
            futs[ex.submit(probe.s_mem, host, now)] = None
            futs[ex.submit(probe.s_boot, host, now)] = None
            for m in DISK_MOUNTS[host]:
                futs[ex.submit(probe.s_disk, host, m, now)] = None
        for host, svcs in CONTAINERS.items():
            for svc in svcs:
                futs[ex.submit(probe.s_container, host, svc, now)] = None
        futs[ex.submit(probe.s_nginx, now)] = None
        results = []
        for f in concurrent.futures.as_completed(futs):
            r = f.result()
            results.extend(r if isinstance(r, list) else [r])
    return results


def required_pre() -> tuple:
    names = []
    for host in ("131", "132", "101", "200"):
        names += [f"{host}.cpu", f"{host}.mem", f"{host}.boot_id"]
        for m in DISK_MOUNTS[host]:
            tag = m.strip("/").replace("/", "_") or "root"
            names.append(f"{host}.disk.{tag}")
    for host, svcs in CONTAINERS.items():
        for svc in svcs:
            names += [f"{host}.{svc}.fingerprint", f"{host}.{svc}.oom", f"{host}.{svc}.running"]
    names += ["101.nginx.fingerprint", "101.nginx.running"]
    return tuple(names)


def required_full() -> tuple:
    return required_pre() + ("200.pressure.identity", "child.online",
                             "child.login_fail", "child.handshake_fail")


def write_jsonl(path: str, obj: dict) -> None:
    with open(path, "a") as f:
        f.write(json.dumps(obj, ensure_ascii=False, default=str) + "\n")


def stop_via_ssh(cfg: dict) -> int:
    r = subprocess.run(SSH_BASE + [H["200"],
                       f"cd {cfg['root200']} && bash scripts/stop-pressure.sh --run-id {cfg['run_id']} --results-dir runs"],
                       capture_output=True, text=True, timeout=120)
    print(f"[guard] stop-pressure exit={r.returncode} out={r.stdout.strip()} err={r.stderr.strip()}")
    return r.returncode


def cmd_baseline(cfg) -> int:
    probe = Probe(cfg)
    now = time.monotonic()
    samples = build_samples(probe, now)
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
        extra = list(ex.map(lambda f: f.result(), [
            ex.submit(probe.s_pressure, now), ex.submit(probe.s_event_counts, now)]))
        for r in extra:
            samples.extend(r if isinstance(r, list) else [r])
    doc = {
        "frozenAt": datetime.now(timezone.utc).isoformat(),
        "requiredPre": list(required_pre()),
        "requiredFull": list(required_full()),
        "diskMounts": DISK_MOUNTS,
        "samples": [s.__dict__ for s in samples],
    }
    with open(os.path.join(cfg["out"], "baseline.json"), "w") as f:
        json.dump(doc, f, ensure_ascii=False, indent=1, default=str)
    bad = [s.name for s in samples if not s.ok]
    print(f"[baseline] samples={len(samples)} invalid={len(bad)} {bad[:5]}")
    return 0 if not bad else 1


def cmd_run(cfg) -> int:
    probe = Probe(cfg)
    cfg_core = GuardConfig(required=required_pre())
    state = GuardState(cfg_core, start_mono=time.monotonic())
    state.start_mono = time.monotonic()
    guard_pid = os.getpid()
    ident = {"role": "c1-guard", "pid": guard_pid, "runId": cfg["run_id"],
             "startedAtEpoch": time.time(), "requiredPre": list(required_pre()),
             "requiredFull": list(required_full())}
    with open(os.path.join(cfg["out"], "guard-identity.json"), "w") as f:
        json.dump(ident, f, indent=1)
    print(f"[guard] run start pid={guard_pid} runId={cfg['run_id']}", flush=True)

    phase = "pre-start"
    full_since = None
    steady_end_set = False
    cycle = 0
    stop_record = None
    try:
        while True:
            cycle += 1
            now = time.monotonic()
            core_cfg = cfg_core if phase == "pre-start" else GuardConfig(required=required_full())
            samples = build_samples(probe, now)
            with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
                f1 = ex.submit(probe.s_pressure, now)
                f2 = ex.submit(probe.s_event_counts, now)
                for r in (f1.result(), f2.result()):
                    samples.extend(r if isinstance(r, list) else [r])
            triggers = evaluate_cycle(state, core_cfg, samples, now)

            # 相位切换：child 指标身份就绪（≤30s 期限由 missing 计时兜底）
            if phase == "pre-start":
                id_ok = any(s.name == "200.pressure.identity" and s.ok for s in samples)
                if id_ok:
                    phase = "full"
                    full_since = now
                    print(f"[guard] phase switch → full (cycle {cycle})", flush=True)
            if phase == "full" and not steady_end_set:
                r = subprocess.run(SSH_BASE + [H["200"],
                                   f"head -1 {cfg['root200']}/runs/{cfg['run_id']}/windows.jsonl 2>/dev/null"],
                                   capture_output=True, text=True, timeout=8)
                line = r.stdout.strip()
                if line:
                    try:
                        start_ms = json.loads(line)["startMs"]
                        steady_end_wall = (start_ms + 360_000) / 1000.0  # warmup60+steady300
                        state.steady_end_mono = now + (steady_end_wall - time.time())
                        steady_end_set = True
                        print(f"[guard] steady_end_mono set from windows startMs={start_ms}", flush=True)
                    except (json.JSONDecodeError, KeyError):
                        pass

            renewed = False
            if state.all_required_good:
                subprocess.run(SSH_BASE + [H["200"], f"touch {cfg['lease_file']}"],
                               capture_output=True, text=True, timeout=8)
                renewed = True

            write_jsonl(os.path.join(cfg["out"], "samples.jsonl"), {
                "cycle": cycle, "mono": now, "wall": time.time(), "phase": phase,
                "renewed": renewed, "allRequiredGood": state.all_required_good,
                "triggers": [t.__dict__ for t in triggers],
                "samples": [s.__dict__ for s in samples],
            })
            for t in triggers:
                print(f"[guard] TRIGGER {t.kind} {t.name}: {t.detail}", flush=True)

            if triggers:
                # 先落盘原因/样本，再仅调用现有 stop-pressure 准确 runId
                with open(os.path.join(cfg["out"], "triggers.json"), "a") as f:
                    json.dump({"mono": now, "wall": time.time(),
                               "triggers": [t.__dict__ for t in triggers],
                               "lastSamples": [s.__dict__ for s in samples]}, f, ensure_ascii=False, indent=1)
                code = stop_via_ssh(cfg)
                # 等待 child/wrapper 退出码落盘（stop-pressure 自身已等 child 退出）
                child_code = wrapper_code = None
                for _ in range(12):
                    r = subprocess.run(SSH_BASE + [H["200"],
                        f"cat {cfg['root200']}/runs/{cfg['run_id']}/exit-status 2>/dev/null | grep '^exit_code=' ; "
                        f"cat {cfg['root200']}/runs/{cfg['run_id']}.launcher-exit 2>/dev/null"],
                        capture_output=True, text=True, timeout=10)
                    if "exit_code=" in r.stdout and r.stdout.strip().splitlines()[1:]:
                        child_code = r.stdout.split("exit_code=")[1].split()[0]
                        wrapper_code = r.stdout.strip().splitlines()[-1]
                        break
                    time.sleep(2.5)
                stop_record = {"reason": [t.__dict__ for t in triggers], "stopExit": code,
                               "childExit": child_code, "wrapperExit": wrapper_code,
                               "atCycle": cycle, "wall": time.time()}
                with open(os.path.join(cfg["out"], "stop-record.json"), "w") as f:
                    json.dump(stop_record, f, ensure_ascii=False, indent=1)
                print(f"[guard] protection triggered; stop-pressure exit={code} child={child_code} wrapper={wrapper_code}", flush=True)
                return 20

            # 正常结束：wrapper 退出文件出现
            r = subprocess.run(SSH_BASE + [H["200"],
                               f"test -f {cfg['root200']}/runs/{cfg['run_id']}/launcher-exit && cat {cfg['root200']}/runs/{cfg['run_id']}/launcher-exit || echo RUNNING"],
                               capture_output=True, text=True, timeout=8)
            if r.stdout.strip() != "RUNNING":
                wrapper_exit = r.stdout.strip()
                print(f"[guard] wrapper exited code={wrapper_exit}; removing lease → watchdog 收尾", flush=True)
                subprocess.run(SSH_BASE + [H["200"], f"rm -f {cfg['lease_file']}"],
                               capture_output=True, text=True, timeout=8)
                with open(os.path.join(cfg["out"], "guard-end.json"), "w") as f:
                    json.dump({"normalEnd": True, "wrapperExit": wrapper_exit,
                               "cycles": cycle, "wall": time.time()}, f, indent=1)
                return 0
            time.sleep(5.0)
    except KeyboardInterrupt:
        print("[guard] interrupted", flush=True)
        return 130
    except Exception as e:
        # guard 自身异常：尽力定向停止并标记保护失败，绝不悄悄退出继续无人看守
        import traceback
        with open(os.path.join(cfg["out"], "PROTECTION_FAILED.json"), "w") as f:
            json.dump({"error": repr(e), "trace": traceback.format_exc(),
                       "wall": time.time()}, f, indent=1)
        print(f"[guard] GUARD ERROR: {e!r} — attempting targeted stop", flush=True)
        try:
            code = stop_via_ssh(cfg)
            with open(os.path.join(cfg["out"], "PROTECTION_FAILED.json")) as f:
                doc = json.load(f)
            doc["stopExit"] = code
            with open(os.path.join(cfg["out"], "PROTECTION_FAILED.json"), "w") as f:
                json.dump(doc, f, indent=1)
        except Exception as e2:
            print(f"[guard] targeted stop also failed: {e2!r}", flush=True)
        return 3


def cmd_verify_end(cfg) -> int:
    checks = {}
    ok, out = ssh(H["200"], "pgrep -af im-stress-test | grep -v pgrep || echo NO_PROC", 8.0)
    checks["noPressureProcess"] = "NO_PROC" in out
    ok, out = ssh(H["200"], "ss -ltn | grep -q ':19000 ' && echo BUSY || echo FREE", 8.0)
    checks["metricsPortReleased"] = "FREE" in out
    ok, out = ssh(H["200"],
                  f"python3 -c \"import json;s=json.load(open('{cfg['root200']}/runs/{cfg['run_id']}/summary.json'));"
                  f"print(json.dumps({{'outcome':s.get('outcome'),'stop':s.get('stopReason'),"
                  f"'cleanup':s.get('cleanupResult'),'conn':s.get('connection'),'phaseTimes':s.get('phaseTimes')}}))\"", 8.0)
    checks["summaryFetchOk"] = ok
    if ok:
        checks["summary"] = json.loads(out)
    with open(os.path.join(cfg["out"], "final-checks.json"), "w") as f:
        json.dump(checks, f, ensure_ascii=False, indent=1)
    print(json.dumps(checks, ensure_ascii=False, indent=1)[:800])
    return 0 if checks.get("noPressureProcess") and checks.get("metricsPortReleased") else 1


def main() -> int:
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("baseline", "run", "verify-end"):
        p = sub.add_parser(name)
        p.add_argument("--out", required=True)
        p.add_argument("--run-id", required=True)
        p.add_argument("--root200", default="/home/xzll/ch08-k0-d")
        p.add_argument("--lease-file", default="/home/xzll/ch08-k0-d/runs/c1-lease")
    a = ap.parse_args()
    cfg = vars(a)
    os.makedirs(a.out, exist_ok=True)
    if a.cmd == "baseline":
        return cmd_baseline(cfg)
    if a.cmd == "run":
        return cmd_run(cfg)
    if a.cmd == "verify-end":
        return cmd_verify_end(cfg)
    return 2


if __name__ == "__main__":
    sys.exit(main())
