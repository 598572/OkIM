package internal

import (
	"log"
	"math/rand"
	"time"
)

// GroupScenario 群聊消息 QPS 测试
type GroupScenario struct{}

func (s *GroupScenario) Name() string { return "群聊QPS" }

func (s *GroupScenario) Run(config *Config) error {
	pool := NewPool(config)

	log.Println("=== 阶段1: 建立连接 ===")
	if err := pool.ConnectAll(); err != nil {
		return err
	}
	n := pool.ClientCount()
	if n < 2 {
		return errNotEnoughConnections
	}

	// 使用一个固定的 groupID（压测用）
	groupID := int64(9000000001)

	log.Printf("=== 阶段2: 群消息压测 (速率: %d msg/s, 持续: %v) ===", config.Rate, config.Duration)
	content := config.Content
	if content == "" {
		content = "stress test group message"
	}

	interval := time.Second / time.Duration(config.Rate)
	timeout := time.After(config.Duration)
	ticker := time.NewTicker(interval)
	defer ticker.Stop()

	startTime := time.Now()
	msgCount := 0

	for {
		select {
		case <-ticker.C:
			fromIdx := rand.Intn(n)
			from := pool.Client(fromIdx)
			if from == nil {
				continue
			}

			if err := from.SendGroup(groupID, content); err != nil {
				log.Printf("发送失败: %v", err)
				continue
			}

			msgCount++
			if msgCount%1000 == 0 {
				elapsed := time.Since(startTime).Seconds()
				log.Printf("已发送 %d 条群消息, 实际速率: %.0f msg/s", msgCount, float64(msgCount)/elapsed)
			}

		case <-timeout:
			elapsed := time.Since(startTime).Seconds()
			log.Printf("=== 压测完成 ===")
			log.Printf("总群消息数: %d, 平均速率: %.0f msg/s, 持续: %.1fs", msgCount, float64(msgCount)/elapsed, elapsed)
			pool.CloseAll()
			return nil
		}
	}
}
