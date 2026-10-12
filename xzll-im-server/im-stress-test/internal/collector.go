package internal

import (
	"strconv"
	"sync"
	"sync/atomic"
)

// Collector 在线收集器：事件落盘（事实源）+ 有界去重缓存 + 原子计数（观测镜像）。
// 报告一律由事件回放重算（recon.go），在线计数只用于窗口汇总与实时观测。
type Collector struct {
	log *EventLog

	dedupMu    sync.Mutex
	dedup      map[string]bool
	dedupCap   int
	dedupOver  int64 // 在线缓存溢出次数（精确重复由回放计算，不丢失证据）

	counters sync.Map // name → *atomic.Int64
}

func NewCollector(el *EventLog, dedupCap int) *Collector {
	if dedupCap <= 0 {
		dedupCap = 1 << 20
	}
	return &Collector{log: el, dedup: make(map[string]bool), dedupCap: dedupCap}
}

// Emit 记录一条事件（带序号）并累加同名计数。
func (c *Collector) Emit(ev Event) {
	if c == nil || c.log == nil {
		return
	}
	c.log.Emit(ev)
	c.inc(ev.T)
}

func (c *Collector) inc(name string) {
	v, _ := c.counters.LoadOrStore(name, &atomic.Int64{})
	v.(*atomic.Int64).Add(1)
}

// Get 读取在线计数（观测镜像）。
func (c *Collector) Get(name string) int64 {
	if c == nil {
		return 0
	}
	if v, ok := c.counters.Load(name); ok {
		return v.(*atomic.Int64).Load()
	}
	return 0
}

// PushDupKey 推送去重键：(接收用户, 服务端 msgId)——服务端重试重推保持同一 msgId。
func PushDupKey(recipient, serverMsgID uint64) string {
	return strconv.FormatUint(recipient, 10) + "|" + strconv.FormatUint(serverMsgID, 10)
}

// IsDupPush 在线判重：首次见返回 false 并登记；重复见返回 true。
// 缓存超限后退化为「不判重」（返回 false 并计溢出）——重复判定改由事件回放精确计算，
// 溢出本身作为证据不完整信号上报（Dropped/DedupOverflow 由报告合并呈现）。
func (c *Collector) IsDupPush(key string) bool {
	if c == nil {
		return false
	}
	c.dedupMu.Lock()
	defer c.dedupMu.Unlock()
	if c.dedup[key] {
		return true
	}
	if len(c.dedup) >= c.dedupCap {
		c.dedupOver++
		return false
	}
	c.dedup[key] = true
	return false
}

// DedupOverflow 在线去重缓存溢出次数。
func (c *Collector) DedupOverflow() int64 {
	if c == nil {
		return 0
	}
	c.dedupMu.Lock()
	defer c.dedupMu.Unlock()
	return c.dedupOver
}

// Dropped 透传事件日志溢出计数。
func (c *Collector) Dropped() int64 {
	if c == nil || c.log == nil {
		return 0
	}
	return c.log.Dropped()
}

func (c *Collector) Close() error {
	if c == nil || c.log == nil {
		return nil
	}
	return c.log.Close()
}
