package internal

import "time"

type Config struct {
	Scenario    string        // connection / c2c / group / mixed
	Targets     []string      // im-connect 地址列表（白名单校验）
	Connections int           // 总连接数（≤ MaxConnections=100）
	RampUp      int           // 每秒新增连接数
	Rate        int           // 消息速率 (msg/s)（全局速率模式）
	Duration    time.Duration // 场景持续时间
	MetricsAddr string        // Prometheus 指标监听地址
	Heartbeat   time.Duration // 心跳间隔（WS Ping，必须 < 30s 服务端读空闲阈值）
	Content     string        // 消息内容

	// ===== 契约版新增：真实登录与冒烟语义 =====
	AccountsCSV   string        // 仓库外账号文件 username,password（权限 600）
	AuthBase      string        // 登录入口（白名单校验），例 http://192.168.1.101:8090
	DeviceType    string        // 登录 device_type（1=android）
	MsgInterval   time.Duration // 每用户发消息间隔；>0 时 c2c 场景按此节奏发（冒烟模式），=0 用全局 Rate
	AckTimeout    time.Duration // 服务端 ACK 等待超时
	RunID         string        // 唯一 runId（报告/结果目录隔离）
	ResultsDir    string        // 结果根目录（默认 runs/）

	// 兼容旧参数：真实登录模式下 uid 来自 JWT，BaseUID/MachineID 不再参与用户身份
	BaseUID   int64
	MachineID int64
}
