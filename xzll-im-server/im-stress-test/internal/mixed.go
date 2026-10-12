package internal

import (
	"log"
	"math/rand"
	"time"
)

// MixedScenario 混合负载测试: 70% C2C + 20% Group + 10% 空闲
type MixedScenario struct{}

func (s *MixedScenario) Name() string { return "混合负载" }

func (s *MixedScenario) Run(config *Config) error {
	pool := NewPool(config)

	log.Println("=== 阶段1: 建立连接 ===")
	if err := pool.ConnectAll(); err != nil {
		return err
	}
	n := pool.ClientCount()
	if n < 2 {
		return errNotEnoughConnections
	}

	groupID := int64(9000000001)
	content := config.Content
	if content == "" {
		content = "stress test message"
	}

	totalRate := config.Rate
	c2cRate := int(float64(totalRate) * 0.7)
	groupRate := int(float64(totalRate) * 0.2)
	// 10% 空闲，不发送

	log.Printf("=== 阶段2: 混合压测 (C2C: %d/s, Group: %d/s, 空闲: %d/s, 持续: %v) ===",
		c2cRate, groupRate, totalRate-c2cRate-groupRate, config.Duration)

	c2cInterval := time.Second / time.Duration(max(c2cRate, 1))
	groupInterval := time.Second / time.Duration(max(groupRate, 1))
	timeout := time.After(config.Duration)

	c2cTicker := time.NewTicker(c2cInterval)
	groupTicker := time.NewTicker(groupInterval)
	defer c2cTicker.Stop()
	defer groupTicker.Stop()

	startTime := time.Now()
	c2cCount := 0
	groupCount := 0

	for {
		select {
		case <-c2cTicker.C:
			fromIdx := rand.Intn(n)
			toIdx := (fromIdx + 1 + rand.Intn(n-1)) % n
			from := pool.Client(fromIdx)
			to := pool.Client(toIdx)
			if from == nil || to == nil {
				continue
			}
			if err := from.SendC2C(to.UserID(), content); err == nil {
				c2cCount++
			}

		case <-groupTicker.C:
			fromIdx := rand.Intn(n)
			from := pool.Client(fromIdx)
			if from == nil {
				continue
			}
			if err := from.SendGroup(groupID, content); err == nil {
				groupCount++
			}

		case <-timeout:
			elapsed := time.Since(startTime).Seconds()
			log.Printf("=== 混合压测完成 ===")
			log.Printf("C2C: %d 条 (%.0f/s), Group: %d 条 (%.0f/s), 持续: %.1fs",
				c2cCount, float64(c2cCount)/elapsed, groupCount, float64(groupCount)/elapsed, elapsed)
			pool.CloseAll()
			return nil
		}
	}
}

func max(a, b int) int {
	if a > b {
		return a
	}
	return b
}
