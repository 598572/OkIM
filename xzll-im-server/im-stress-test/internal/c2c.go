package internal

import (
	"errors"
	"log"
	"math/rand"
	"sync"
	"sync/atomic"
	"time"
)

// C2CScenario 单聊消息测试。
// 冒烟模式（config.MsgInterval > 0）：固定配对（SmokePair），每用户独立 goroutine 按间隔发消息，
//   等待服务端 ACK；connections==1 时无在线配对，只验登录/建连/心跳链路。
// 速率模式（MsgInterval == 0，历史行为）：全局 Rate ticker，在线池内随机配对。
type C2CScenario struct{}

func (s *C2CScenario) Name() string { return "单聊" }

// SmokePair 固定配对（纯函数，可单测）：发送方 i 固定发给接收方 (i + n/2) % n。
// n>=2 时保证 from != to 且所有连接都参与收发；n==1 返回 -1（无配对）。
func SmokePair(i, n int) int {
	if n < 2 {
		return -1
	}
	return (i + n/2) % n
}

func (s *C2CScenario) Run(config *Config) error {
	pool := NewPool(config)

	log.Println("=== 阶段1: 登录 + 建立连接 ===")
	if err := pool.ConnectAll(); err != nil {
		return err
	}
	n := pool.ClientCount()
	if n < 2 {
		if config.MsgInterval > 0 {
			// 1 用户冒烟：只验登录/建连/心跳，保持连接直到时长结束
			log.Printf("仅 %d 个连接，无在线配对，保持连接（登录/建连/心跳验证模式）%v", n, config.Duration)
			time.Sleep(config.Duration)
			pool.CloseAll()
			return nil
		}
		return errNotEnoughConnections
	}

	content := config.Content
	if content == "" {
		content = "stress test message"
	}

	if config.MsgInterval > 0 {
		return runSmokeMode(pool, config, n, content)
	}
	return runRateMode(pool, config, n, content)
}

// runSmokeMode 冒烟模式：固定配对、每用户固定间隔、等待服务端 ACK、统计齐全
func runSmokeMode(pool *Pool, config *Config, n int, content string) error {
	log.Printf("=== 阶段2: 冒烟消息压测（固定配对，每用户间隔 %v，持续 %v）===", config.MsgInterval, config.Duration)

	var ackOk, ackTimeout, sendErr, planned atomic.Int64
	var wg sync.WaitGroup
	// 注意：不能用共享的 time.After channel（其值只发送一次，多 goroutine 共享只有一个能收到退出信号）
	deadline := time.Now().Add(config.Duration)

	for i := 0; i < n; i++ {
		from := pool.Client(i)
		to := pool.Client(SmokePair(i, n))
		if from == nil || to == nil {
			continue
		}
		wg.Add(1)
		go func(from, to *WSClient, idx int) {
			defer wg.Done()
			ticker := time.NewTicker(config.MsgInterval)
			defer ticker.Stop()
			for time.Now().Before(deadline) {
				select {
				case <-ticker.C:
					planned.Add(1)
					res := from.SendC2CAwaitAck(to.UserID(), content, config.AckTimeout)
					switch {
					case res.Err == "":
						ackOk.Add(1)
					case res.Err == "server ack timeout":
						ackTimeout.Add(1)
					default:
						sendErr.Add(1)
					}
				case <-from.Done():
					return
				}
			}
		}(from, to, i)
	}

	wg.Wait()

	log.Printf("=== 冒烟完成 ===")
	log.Printf("计划发送: %d, 服务端ACK成功: %d, ACK超时: %d, 发送异常: %d",
		planned.Load(), ackOk.Load(), ackTimeout.Load(), sendErr.Load())
	pool.CloseAll()
	return nil
}

// runRateMode 历史速率模式：全局 Rate，随机在线配对（ACK 等待在独立 goroutine，不阻塞速率）
func runRateMode(pool *Pool, config *Config, n int, content string) error {
	log.Printf("=== 阶段2: 消息压测 (速率: %d msg/s, 持续: %v) ===", config.Rate, config.Duration)

	interval := time.Second / time.Duration(config.Rate)
	timeout := time.After(config.Duration)
	ticker := time.NewTicker(interval)
	defer ticker.Stop()

	startTime := time.Now()
	var msgCount atomic.Int64
	var wg sync.WaitGroup

	for {
		select {
		case <-ticker.C:
			fromIdx := rand.Intn(n)
			toIdx := (fromIdx + 1 + rand.Intn(n-1)) % n

			from := pool.Client(fromIdx)
			to := pool.Client(toIdx)
			if from == nil || to == nil {
				continue
			}

			wg.Add(1)
			go func(from, to *WSClient) {
				defer wg.Done()
				res := from.SendC2CAwaitAck(to.UserID(), content, config.AckTimeout)
				if res.Err != "" && res.Err != "server ack timeout" {
					log.Printf("发送失败: %s", res.Err)
				}
			}(from, to)

			c := msgCount.Add(1)
			if c%1000 == 0 {
				elapsed := time.Since(startTime).Seconds()
				log.Printf("已发送 %d 条消息, 实际速率: %.0f msg/s", c, float64(c)/elapsed)
			}

		case <-timeout:
			elapsed := time.Since(startTime).Seconds()
			wg.Wait()
			log.Printf("=== 压测完成 ===")
			log.Printf("总消息数: %d, 平均速率: %.0f msg/s, 持续: %.1fs", msgCount.Load(), float64(msgCount.Load())/elapsed, elapsed)
			pool.CloseAll()
			return nil
		}
	}
}

var errNotEnoughConnections = errors.New("至少需要 2 个连接")
