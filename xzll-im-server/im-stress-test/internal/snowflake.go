package internal

import (
	"sync"
	"time"
)

// 压缩雪花ID生成器（42位），移植自 im-stress-gatling UserIdGenerator
// 结构: [32 bits: seconds since 2022-01-01] [4 bits: machineId] [6 bits: sequence]
const epoch = 1640995200 // 2022-01-01 00:00:00 UTC

type SnowflakeGenerator struct {
	mu        sync.Mutex
	machineID int64
	sequence  int64
	lastTs    int64
}

func NewSnowflakeGenerator(machineID int64) *SnowflakeGenerator {
	return &SnowflakeGenerator{machineID: machineID & 0xF}
}

func (g *SnowflakeGenerator) Next() int64 {
	g.mu.Lock()
	defer g.mu.Unlock()

	ts := time.Now().Unix() - epoch
	if ts == g.lastTs {
		g.sequence = (g.sequence + 1) & 63
	} else {
		g.sequence = 0
		g.lastTs = ts
	}
	return (ts << 10) | (g.machineID << 6) | g.sequence
}

// 批量生成 userId 列表
func GenerateUserIDs(machineID int64, count int, startSeq int64) []int64 {
	gen := NewSnowflakeGenerator(machineID)
	// 为了保证ID连续可预测，直接按序号算
	baseTs := time.Now().Unix() - epoch
	ids := make([]int64, count)
	for i := 0; i < count; i++ {
		seq := (startSeq + int64(i)) & 63
		ts := baseTs + ((startSeq + int64(i)) >> 6)
		ids[i] = (ts << 10) | (gen.machineID << 6) | seq
	}
	return ids
}
