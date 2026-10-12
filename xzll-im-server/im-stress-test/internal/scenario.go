package internal

import (
	"fmt"
	"time"
)

// Scenario 压测场景接口
type Scenario interface {
	Name() string
	Run(config *Config) error
}

// GetScenario 根据名称返回场景实例
func GetScenario(name string) (Scenario, error) {
	switch name {
	case "connection":
		return &ConnectionScenario{}, nil
	case "c2c":
		return &C2CScenario{}, nil
	case "group":
		return &GroupScenario{}, nil
	case "mixed":
		return &MixedScenario{}, nil
	default:
		return nil, fmt.Errorf("unknown scenario: %s (available: connection, c2c, group, mixed)", name)
	}
}

// 连接阶梯配置
type rampStage struct {
	connections int
	holdTime    time.Duration
}

// buildRampStages 构建连接阶梯
func buildRampStages(totalConnections int) []rampStage {
	stages := []rampStage{}
	for _, n := range []int{1000, 5000, 10000, 20000, 50000} {
		if totalConnections >= n {
			stages = append(stages, rampStage{connections: n, holdTime: 30 * time.Second})
		}
	}
	// 最后加上目标值
	if len(stages) == 0 || stages[len(stages)-1].connections < totalConnections {
		stages = append(stages, rampStage{connections: totalConnections, holdTime: 0})
	}
	return stages
}
