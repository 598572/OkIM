# IM 压测工具（2026-09-04 契约版：真实登录 + 双向 ACK）

> **重大更新（ch08 压测环境整理）**：本工具已改为**真实登录契约版**——
> ① 每个连接用独立账号真实登录 `POST {AUTH_BASE}/im-auth/oauth/token` 拿 JWT，握手 header 带 `token/uid`（不再依赖测试模式鉴权）；
> ② 发送 C2C 后按 clientMsgId 等待服务端 C2C_ACK(status=1)；收到推送自动回 C2C_ACK(status=3, from/to 对调)；
> ③ 目标白名单硬限制（`192.168.1.131:10001` / `192.168.1.101:8090`）+ 连接数硬上限 **100**（冒烟阶段，放开需人工批准并改 `internal/policy.go`）；
> ④ 唯一 runId + 结果目录（runs/<runId>/run.log + summary.json）。
> 下文旧章节中的「直连 131/132 双机」「过万连接」「免登录」用法已**作废**，仅留作历史参考。

自研 Go 语言 WebSocket 压测客户端，模拟真实 Flutter SDK 行为，对 im-connect 长连接层进行压力测试。

## 快速开始（契约版）

```bash
# 编译（Mac 本机）+ 单元测试
make test build

# 交叉编译 Linux（200 发压机用）
make build-linux

# 冒烟运行（单机直连 131，1 用户，只验登录/建连/心跳链路）
./bin/im-stress-test -scenario=c2c -targets=192.168.1.131:10001 -connections=1 \
    -ramp-up=1 -msg-interval=5s -duration=2m \
    -accounts-csv=/path/to/accounts.csv   # 仓库外账号文件 username,password，权限 600

# 冒烟运行（10 用户固定配对收发，每用户 5s 一条）
./bin/im-stress-test -scenario=c2c -targets=192.168.1.131:10001 -connections=10 \
    -ramp-up=1 -msg-interval=5s -duration=3m -accounts-csv=/path/to/accounts.csv

# 冒烟运行（双节点经 101 Nginx，100 用户）
./bin/im-stress-test -scenario=c2c -targets=192.168.1.101:8090 -connections=100 \
    -ramp-up=3 -msg-interval=5s -duration=5m -accounts-csv=/path/to/accounts.csv
```

### 参数（契约版新增）

| 参数 | 说明 |
|---|---|
| `-accounts-csv` | 仓库外账号文件（每行 `username,password`，支持表头/`#`注释；权限 600），**必填** |
| `-auth-base` | 登录入口，默认 `http://192.168.1.101:8090`（白名单校验，凭据只发白名单主机） |
| `-device-type` | 登录 device_type，默认 `1`（android） |
| `-msg-interval` | 每用户发消息间隔（如 `5s`）；>0 时 c2c 走冒烟模式（固定配对 `(i+n/2)%n`），=0 走全局 `-rate` |
| `-ack-timeout` | 服务端 ACK 等待超时，默认 `10s` |
| `-heartbeat` | WS Ping 心跳间隔，默认 `25s`（强制 `<30s`，对齐服务端读空闲阈值） |
| `-run-id` | 唯一 runId（空=自动生成），报告写入 `<results-dir>/<runId>/` |
| `-results-dir` | 结果目录根，默认 `runs` |

安全策略（`internal/policy.go`，违规直接拒绝运行）：
- 目标白名单：`192.168.1.131:10001`（单机直连）/ `192.168.1.101:8090`（双节点 Nginx）；
- 连接数 ≤ 100；心跳 < 30s；登录入口白名单。

协议契约（源码实读，2026-09-04）：
- 登录响应 `WebBaseResponse{code=1, data.token}`，userId 解析自 JWT payload `id` claim；
- 服务端 ACK：`ImProtoResponse{type=C2C_ACK, payload=C2CAckReq{clientMsgId, msgId, from=0, status=1}}`；
- 推送：`type=C2C_MSG_PUSH, payload=C2CMsgPush`；客户端回 ACK `status=3`，from/to 与推送对调（SDK `_sendSmartAck` 同源）。

## 旧版快速开始（已作废，历史参考）


## 命令行参数

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `--scenario` | `connection` | 压测场景：`connection` / `c2c` / `group` / `mixed` |
| `--targets` | `192.168.1.131:8085` | im-connect 地址，多个用逗号分隔（轮询分配） |
| `--connections` | `100` | 总连接数 |
| `--ramp-up` | `100` | 每秒新增连接数 |
| `--rate` | `1000` | 消息速率 (msg/s)，c2c/group/mixed 场景使用 |
| `--duration` | `5m` | 压测持续时间 |
| `--machine-id` | `0` | 雪花ID的 machineID (0-15) |
| `--metrics-addr` | `:19000` | Prometheus 指标监听地址 |
| `--content` | `stress test message` | 消息内容 |

## 四个压测场景

### 1. 连接容量测试 (`connection`)

测试单节点最大连接数。阶梯式加压：1K → 5K → 10K → 50K，每阶段稳定 30 秒观察。

```bash
./im-stress-test --scenario=connection \
  --targets=192.168.1.131:8085,192.168.1.132:8085 \
  --connections=10000 --ramp-up=200
```

观察指标：`netty_connections_active`、CPU、内存、FD 数、GC

### 2. 单聊 QPS 测试 (`c2c`)

测试 C2C 消息最大吞吐量。随机发送者向随机接收者发消息。

```bash
./im-stress-test --scenario=c2c \
  --targets=192.168.1.131:8085,192.168.1.132:8085 \
  --connections=1000 --rate=1000 --duration=5m
```

观察指标：`im_dispatch_duration_seconds`、`netty_request_latency_seconds`、gRPC 延迟

### 3. 群聊 QPS 测试 (`group`)

测试群消息广播能力。所有连接作为群成员，随机发送者发群消息。

```bash
./im-stress-test --scenario=group \
  --targets=192.168.1.131:8085,192.168.1.132:8085 \
  --connections=500 --rate=500 --duration=5m
```

### 4. 混合负载测试 (`mixed`)

模拟真实场景：70% C2C + 20% Group + 10% 空闲。

```bash
./im-stress-test --scenario=mixed \
  --targets=192.168.1.131:8085,192.168.1.132:8085 \
  --connections=5000 --rate=2000 --duration=10m
```

## 服务端配置（压测前修改）

通过 Nacos 修改 im-connect 配置（需重启）：

| 配置项 | 压测值 | 说明 |
|--------|--------|------|
| `im.netty.auth.enabled` | `false` | 关闭鉴权 |
| `im.netty.security.max-total-connections` | `100000` | 最大总连接数 |
| `im.netty.security.max-connections-per-ip` | `100000` | 单IP最大连接 |
| `im.netty.security.max-connections-per-minute` | `100000` | 连接速率限制 |
| `im.netty.flow-control.max-messages-per-second` | `50000` | 消息速率限制 |

## 客户端 Prometheus 指标

压测客户端在 `:19000` 暴露 Prometheus 指标，已配置在 `prometheus.yml` 的 `stress-test-client` job 中。

| 指标 | 类型 | 说明 |
|------|------|------|
| `stress_connections_active` | Gauge | 当前活跃连接数 |
| `stress_connections_success_total` | Counter | 连接成功数 |
| `stress_connections_failed_total` | Counter | 连接失败数（label: error_type） |
| `stress_messages_sent_total` | Counter | 发送消息数（label: type=c2c/group） |
| `stress_messages_received_total` | Counter | 接收消息数 |
| `stress_message_latency_ms` | Histogram | 消息往返延迟 |
| `stress_connect_duration_ms` | Histogram | 连接建立耗时 |

## 协议实现细节

压测客户端完整模拟 Flutter SDK 行为：

| 环节 | 实现 |
|------|------|
| 连接 | `ws://HOST:8085/websocket?userId={uid}`，header `uid: {uid}` |
| 帧类型 | 仅 BinaryWebSocketFrame（二进制） |
| 信封 | `ImProtoRequest { type: MsgType, payload: bytes }` |
| clientMsgId | UUID → 16 字节 MSB+LSB 大端序 |
| userId | 压缩雪花ID (42位) |
| 心跳 | 每 25 秒发 WebSocket Ping 帧 |
| C2C 消息 | `C2CSendReq { clientMsgId, from, to, format=1, content, time }` |
| 群消息 | `GroupSendReq { from, groupId, format=1, content, time }` |

## 目录结构

```
im-stress-test/
├── main.go                  # 入口 + CLI 参数
├── internal/
│   ├── config.go            # 配置结构体
│   ├── snowflake.go         # 压缩雪花ID生成
│   ├── wsclient.go          # WebSocket 连接管理（心跳+收发）
│   ├── pool.go              # 连接池 + 阶梯 ramp-up
│   ├── proto.go             # Protobuf 消息构建
│   ├── metrics.go           # Prometheus 指标 + HTTPServer
│   ├── scenario.go          # 场景接口
│   ├── connection.go        # 连接容量场景
│   ├── c2c.go               # 单聊 QPS 场景
│   ├── group.go             # 群聊 QPS 场景
│   ├── mixed.go             # 混合负载场景
│   └── proto/               # 生成的 Protobuf Go 代码
├── proto/
│   └── message_service.proto
├── Makefile
├── go.mod
└── README.md
```

## Grafana 监控

压测时配合两个 Dashboard 使用：

| Dashboard | 内容 |
|-----------|------|
| **IM 压测监控总览** | 客户端连接数、消息吞吐、延迟、成功率 |
| **im-connect 服务指标** | 服务端连接、消息分发、gRPC、流控、线程池、内存池 |

压测过程中重点关注：
- 客户端 `stress_message_latency_ms` P99 延迟
- 服务端 `im_dispatch_duration_seconds` P99 延迟
- 服务端 CPU、内存、GC 情况
- 流控丢弃数、线程池队列深度

## 压测建议

1. **先小后大**：从 100 连接开始验证，确认连接和消息收发正常，再逐步加压
2. **单变量**：每次只调一个参数（连接数或消息速率），便于定位瓶颈
3. **观察稳定性**：达到目标 QPS 后持续运行 5-10 分钟，观察是否有内存泄漏或延迟毛刺
4. **分布式执行**：如需 50K+ 连接，在多台机器上同时运行压测客户端，用不同 `--machine-id`
