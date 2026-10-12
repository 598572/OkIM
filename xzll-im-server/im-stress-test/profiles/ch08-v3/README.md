# CH08 v3 档位 profiles（2026-09-17 冻结，配合 stress-test-plan-v3.md §3）

**发压机**：M1 Pro（192.168.1.20），跑法 `caffeinate -i ./bin/im-stress-test -profile <file> -run-id <runId>`；账号/成员数据在 `~/ch08-gen/data/`（仓库外）。

| v3 档位 | profile | 说明 |
|---|---|---|
| S1 单聊直达 18K | `m1-18k-formal.properties` | 正式档 60/300/60/60、1000 连接；降档 15K→12K |
| S1 降档 15K / W3 M1 组合消息侧 | `m1-15k-formal.properties` | 同上阶段模板 |
| S2 群聊摸高 200条/s | `g1-500-200.properties` | 10 万投递/s；降档 150→100 |
| S2 正式 100条/s | `g1-500-100.properties` | 5 万投递/s（v2 已 PASS 的基线档） |
| S3 已读直达 15K+50% | `m1-15k-read50-formal.properties` | 降档 10K |
| S3 降档 / M2 三流用 10K+50% | `m1-10k-read50-formal.properties` | — |
| S7 耐力 m1 10K×30min | `m1-10k-endurance.properties` | 耐力模板 60/1800/60/60，maxRunSec=3600 |

**未含在本目录的档位**：
- **S4 连接 / S5 风暴 / M1、M2 的 c1 侧**：走 102 平台，profiles 在 `102:/home/xzll/ch08-c1-10000/profiles/`（`c1-100k.properties`、`s5-storm-01/10/50.properties`）。
- **S4 120K**：❗当前**不可达** —— `internal/policy.go` 的 `MaxConnections = 100000` 是硬闸门（注释：放宽需人工批准并修改 policy.go）。默认按 100K 档执行；要 120K 需作者批准后改常量 + 重新构建部署 gen。

**新增/改动 profile 必须先过只读预检**（不登录、不建连、不改环境）：

```bash
# 在 M1 Pro 上（或任何有待测账号文件的机器）
./bin/im-stress-test -profile profiles/<x>.properties -preflight
# 输出应含：accounts=… / messages≈… events≈… / 预算 maxPlanEntries=… maxReplayEvents=…
# 校验点：阶段模板（正式 60/300/60/60 或耐力 60/1800/60/60）、m1 连接数=1000、
#         预计条数 ≤ maxPlanEntries、预计事件 ≤ maxReplayEvents（硬上界 2 亿）
```
