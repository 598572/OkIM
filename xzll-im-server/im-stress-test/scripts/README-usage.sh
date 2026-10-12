#!/bin/bash
# ============================================================
#   IM 压测工具 - 使用说明
# ============================================================
#
# 目录: /home/xzll/dosomthing/xzll-im/im-stress-test/
# 二进制: ./im-stress-test
# 脚本:   ./stress-test.sh
#
# 目标服务器:
#   131 im-connect 节点1: 192.168.1.131:10001
#   132 im-connect 节点2: 192.168.1.132:10001
#   双节点: 192.168.1.131:10001,192.168.1.132:10001
#
# ============================================================
#   参数说明
# ============================================================
#
#   --scenario     connection | c2c | group | mixed
#   --targets      目标地址，逗号分隔
#   --connections  总连接数
#   --ramp-up      每秒建连速率
#   --rate         消息发送速率 (msg/s)
#   --duration     持续时间: 30s / 1m / 5m / 1h
#   --group-id     群聊ID (group/mixed场景)
#   --content      消息内容 (默认 "stress test message")
#   --metrics-addr 指标端口 (默认 :19000)
#   --machine-id   分布式机器ID 0-15 (默认 0)
#
# ============================================================
#   快捷脚本（预设场景）
# ============================================================
#
#   ./stress-test.sh conn1k       1K连接 1分钟
#   ./stress-test.sh conn5k       5K连接 2分钟
#   ./stress-test.sh conn10k      10K连接 3分钟
#   ./stress-test.sh c2c          1K连接 1000msg/s 1分钟
#   ./stress-test.sh c2c_high     2K连接 5000msg/s 1分钟
#   ./stress-test.sh group        500连接 500msg/s 1分钟
#   ./stress-test.sh mixed        2K连接 500msg/s 3分钟
#   ./stress-test.sh all          全部跑一遍
#
# ============================================================
#
#  以下为手动命令，可自由修改参数
#
# ============================================================
#   一、连接容量测试
# ============================================================

# 1K 连接 - 快速验证
./im-stress-test --scenario=connection --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=1000 --ramp-up=200 --duration=1m

# 5K 连接
./im-stress-test --scenario=connection --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=5000 --ramp-up=500 --duration=2m

# 10K 连接
./im-stress-test --scenario=connection --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=10000 --ramp-up=500 --duration=3m

# 30K 连接 - 逼近单机上限
./im-stress-test --scenario=connection --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=30000 --ramp-up=500 --duration=5m

# 50K 连接 - 大压力测试
./im-stress-test --scenario=connection --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=50000 --ramp-up=500 --duration=5m

# 100K 连接 - 极限测试（需要服务端内存 32GB+）
./im-stress-test --scenario=connection --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=100000 --ramp-up=500 --duration=5m

# 单节点极限（只打 131）
./im-stress-test --scenario=connection --targets=192.168.1.131:10001 --connections=50000 --ramp-up=500 --duration=5m

# ============================================================
#   二、单聊 QPS 测试
# ============================================================

# 500 msg/s - 基线
./im-stress-test --scenario=c2c --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=1000 --ramp-up=200 --rate=500 --duration=1m

# 1000 msg/s - 常规压力
./im-stress-test --scenario=c2c --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=1000 --ramp-up=200 --rate=1000 --duration=2m

# 3000 msg/s - 中等压力
./im-stress-test --scenario=c2c --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=2000 --ramp-up=200 --rate=3000 --duration=2m

# 5000 msg/s - 高压
./im-stress-test --scenario=c2c --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=3000 --ramp-up=300 --rate=5000 --duration=3m

# 10000 msg/s - 大压力
./im-stress-test --scenario=c2c --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=5000 --ramp-up=500 --rate=10000 --duration=3m

# 20000 msg/s - 极限（需要 RocketMQ/MySQL 等下游能跟上）
./im-stress-test --scenario=c2c --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=10000 --ramp-up=500 --rate=20000 --duration=3m

# 50000 msg/s - 极限压力（需要多机分布式发压）
./im-stress-test --scenario=c2c --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=20000 --ramp-up=500 --rate=50000 --duration=5m

# ============================================================
#   三、群聊 QPS 测试
# ============================================================

# 200 msg/s - 基线
./im-stress-test --scenario=group --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=500 --ramp-up=100 --rate=200 --group-id=10001 --duration=1m

# 500 msg/s - 常规压力
./im-stress-test --scenario=group --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=500 --ramp-up=100 --rate=500 --group-id=10001 --duration=2m

# 1000 msg/s - 中等压力
./im-stress-test --scenario=group --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=1000 --ramp-up=200 --rate=1000 --group-id=10001 --duration=2m

# 3000 msg/s - 高压（群消息会扇出，实际下行压力 = 3000 × 群人数）
./im-stress-test --scenario=group --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=2000 --ramp-up=200 --rate=3000 --group-id=10001 --duration=3m

# 5000 msg/s - 极限
./im-stress-test --scenario=group --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=3000 --ramp-up=300 --rate=5000 --group-id=10001 --duration=3m

# ============================================================
#   四、混合负载测试（模拟真实场景: 70%单聊 + 20%群聊 + 10%空闲）
# ============================================================

# 常规混合 - 2K用户 500msg/s
./im-stress-test --scenario=mixed --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=2000 --ramp-up=200 --rate=500 --group-id=10001 --duration=3m

# 中等混合 - 5K用户 2000msg/s
./im-stress-test --scenario=mixed --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=5000 --ramp-up=500 --rate=2000 --group-id=10001 --duration=5m

# 高压混合 - 10K用户 5000msg/s
./im-stress-test --scenario=mixed --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=10000 --ramp-up=500 --rate=5000 --group-id=10001 --duration=5m

# 极限混合 - 20K用户 10000msg/s
./im-stress-test --scenario=mixed --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=20000 --ramp-up=500 --rate=10000 --group-id=10001 --duration=5m

# 持久战 - 5K用户 1000msg/s 跑 30 分钟（测稳定性）
./im-stress-test --scenario=mixed --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=5000 --ramp-up=500 --rate=1000 --group-id=10001 --duration=30m

# ============================================================
#   五、推荐压测顺序（从小到大逐步加压）
# ============================================================
#
# 第1轮: 连接容量（找到服务器连接上限）
#   1K → 5K → 10K → 30K → 50K → 直到失败
#
# 第2轮: 单聊 QPS（固定连接数，逐步加速）
#   1K连接 500msg/s → 1K → 3K → 5K → 10K → 直到延迟飙升
#
# 第3轮: 群聊 QPS
#   500连接 200msg/s → 500 → 1K → 3K → 5K
#
# 第4轮: 混合负载（模拟真实场景）
#   2K用户 500msg/s 3分钟 → 5K用户 2000msg/s 5分钟 → 加到极限
#
# 第5轮: 稳定性（找到上限后长时间跑）
#   在上限的 70% 负载跑 30 分钟，观察内存是否泄漏、连接是否掉线
#
# ============================================================
#   六、分布式压测（多机同时发压突破单机客户端限制）
# ============================================================
#
# 单个客户端(200)最多约 13 万连接（对两个节点各 65K 端口限制）
# 如需更大压力，在多台机器同时运行，用不同 machine-id 区分用户ID段
#
# 机器A (machine-id=0):
./im-stress-test --scenario=c2c --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=50000 --ramp-up=500 --rate=10000 --duration=5m --machine-id=0 --metrics-addr=:19000

# 机器B (machine-id=1):
./im-stress-test --scenario=c2c --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=50000 --ramp-up=500 --rate=10000 --duration=5m --machine-id=1 --metrics-addr=:19001

# 机器C (machine-id=2):
./im-stress-test --scenario=c2c --targets=192.168.1.131:10001,192.168.1.132:10001 --connections=50000 --ramp-up=500 --rate=10000 --duration=5m --machine-id=2 --metrics-addr=:19002

# ============================================================
#   七、压测时重点观察的 Grafana 指标
# ============================================================
#
# 服务端 (im-connect-detail Dashboard):
#   - 活跃连接数       看是否稳定不掉
#   - 消息吞吐量       看实际 QPS
#   - 消息延迟 P99     超过 100ms 说明开始扛不住
#   - GC 暂停时间      超过 50ms 说明内存压力大
#   - CPU 使用率       持续 90%+ 说明到瓶颈
#   - 内存使用         持续上涨说明可能泄漏
#   - FD 数量          接近 ulimit 上限会有问题
#
# 客户端 (im-stress-test-overview Dashboard):
#   - 连接成功/失败率   失败 > 0 要关注
#   - 消息延迟分布      P99 超过 500ms 说明服务端吃力
#   - 实际发送速率      跟设定速率差距大说明客户端成瓶颈
