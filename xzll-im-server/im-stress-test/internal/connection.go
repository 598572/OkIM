package internal

import (
	"log"
	"time"
)

// ConnectionScenario 纯连接容量测试
type ConnectionScenario struct{}

func (s *ConnectionScenario) Name() string { return "连接容量" }

func (s *ConnectionScenario) Run(config *Config) error {
	stages := buildRampStages(config.Connections)
	pool := NewPool(config)

	for i, stage := range stages {
		// 调整连接数为当前阶梯值
		stageConfig := *config
		stageConfig.Connections = stage.connections
		if i > 0 {
			stageConfig.Connections = stage.connections - stages[i-1].connections
		}

		log.Printf("=== 阶梯 %d: 目标 %d 连接 ===", i+1, stage.connections)

		stagePool := NewPool(&stageConfig)
		if err := stagePool.ConnectAll(); err != nil {
			return err
		}

		if stage.holdTime > 0 {
			log.Printf("保持 %v 观察稳定性...", stage.holdTime)
			time.Sleep(stage.holdTime)
		}
	}

	log.Printf("所有 %d 连接已建立，保持运行直到 Ctrl+C...", config.Connections)
	log.Println("观察 Grafana: netty_connections_active, CPU, 内存, FD 数")

	// 等待用户中断
	select {
	case <-time.After(config.Duration):
		log.Println("持续时间结束")
	case <-time.After(24 * time.Hour):
		// 最大 24 小时
	}

	pool.CloseAll()
	return nil
}
