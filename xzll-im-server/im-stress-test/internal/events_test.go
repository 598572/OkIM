package internal

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"
)

// 07 §8 / 08 §5.1：事件分片落盘是全量对账的事实源；溢出不得静默丢弃证据。

func TestEventLogWriteReplayRoundTrip(t *testing.T) {
	dir := t.TempDir()
	el, err := NewEventLog(dir, EventLogOptions{ChanSize: 64, ShardLines: 3})
	if err != nil {
		t.Fatal(err)
	}
	// 10 条跨多个分片（ShardLines=3 → 4 个分片）
	for i := 0; i < 10; i++ {
		el.Emit(Event{T: "sched", TS: time.Now().UnixMilli(), Logical: "run1:0:1", Kind: "c2c"})
	}
	if err := el.Close(); err != nil {
		t.Fatal(err)
	}

	// 分片文件存在且按序命名
	ents, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	shards := 0
	for _, e := range ents {
		if filepath.Ext(e.Name()) == ".jsonl" {
			shards++
		}
	}
	if shards != 4 {
		t.Fatalf("10 条 / 每片 3 行应有 4 个分片，实际 %d", shards)
	}

	// 回放逐条一致且 Seq 单调
	var got []Event
	err = ReplayEvents(dir, func(ev Event) error { got = append(got, ev); return nil })
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 10 {
		t.Fatalf("回放应得 10 条，得到 %d", len(got))
	}
	for i, ev := range got {
		if ev.T != "sched" || ev.Logical != "run1:0:1" || ev.Kind != "c2c" {
			t.Fatalf("第 %d 条内容不符: %+v", i, ev)
		}
		if ev.Seq != int64(i+1) {
			t.Fatalf("Seq 应从 1 单调递增，第 %d 条为 %d", i, ev.Seq)
		}
	}
}

func TestEventLogCloseFlushesPending(t *testing.T) {
	dir := t.TempDir()
	el, err := NewEventLog(dir, EventLogOptions{ChanSize: 8, ShardLines: 100})
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 5; i++ {
		el.Emit(Event{T: "conf", Logical: "r:a:1"})
	}
	if err := el.Close(); err != nil {
		t.Fatal(err)
	}
	n := 0
	if err := ReplayEvents(dir, func(ev Event) error { n++; return nil }); err != nil {
		t.Fatal(err)
	}
	if n != 5 {
		t.Fatalf("Close 应 flush 全部 5 条，回放得 %d", n)
	}
}

func TestEventLogOverflowCountedNotSilent(t *testing.T) {
	// 缓冲极小 + 不 Close 的情况下灌爆：溢出计数必须可见（证据不完整标记）
	dir := t.TempDir()
	el, err := NewEventLog(dir, EventLogOptions{ChanSize: 2, ShardLines: 100})
	if err != nil {
		t.Fatal(err)
	}
	// 后台写循环也在消费，只能提高灌入速率制造溢出；先关掉消费再灌——用暂停代替：
	el.Pause() // 测试钩子：暂停后台消费
	const total = 5000
	for i := 0; i < total; i++ {
		el.Emit(Event{T: "push", Logical: "r:b:1"})
	}
	dropped := el.Dropped()
	_ = el.Close()
	if dropped == 0 {
		t.Fatalf("灌 %d 条到容量 2 的缓冲应有溢出计数，得到 0（静默丢弃=证据造假）", total)
	}
	if dropped >= total {
		t.Fatalf("溢出计数异常：%d / %d", dropped, total)
	}
}

func TestEventLogCloseTwiceSafe(t *testing.T) {
	dir := t.TempDir()
	el, _ := NewEventLog(dir, EventLogOptions{ChanSize: 4, ShardLines: 10})
	el.Emit(Event{T: "phase", Detail: "warmup"})
	if err := el.Close(); err != nil {
		t.Fatal(err)
	}
	if err := el.Close(); err != nil {
		t.Fatalf("重复 Close 应幂等，得到 %v", err)
	}
}

// R03-1：并发 Emit/Close 不得 send on closed channel panic；已入队事件不静默消失。
func TestEventLogConcurrentEmitClose(t *testing.T) {
	for round := 0; round < 20; round++ {
		dir := t.TempDir()
		el, _ := NewEventLog(dir, EventLogOptions{ChanSize: 8, ShardLines: 1000})
		var wg sync.WaitGroup
		for g := 0; g < 4; g++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				for i := 0; i < 200; i++ {
					el.Emit(Event{T: "push", Logical: "r:a:1"})
				}
			}()
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			time.Sleep(time.Duration(round) * time.Millisecond)
			_ = el.Close()
		}()
		wg.Wait()
		_ = el.Close()
		n := 0
		if err := ReplayEvents(dir, func(ev Event) error { n++; return nil }); err != nil {
			t.Fatalf("round %d 回放失败: %v", round, err)
		}
		if int64(n)+el.Dropped() != 800 {
			t.Fatalf("round %d: 落盘 %d + 溢出 %d 必须=800（每条要么落盘要么计入溢出）", round, n, el.Dropped())
		}
	}
}

// R03-3：并发下 Seq 必须唯一且全覆盖。
func TestEventLogSeqUniqueUnderConcurrency(t *testing.T) {
	dir := t.TempDir()
	el, _ := NewEventLog(dir, EventLogOptions{ChanSize: 4096, ShardLines: 100000})
	var wg sync.WaitGroup
	const goroutines, per = 8, 500
	for g := 0; g < goroutines; g++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := 0; i < per; i++ {
				el.Emit(Event{T: "conf", Logical: "r:a:1"})
			}
		}()
	}
	wg.Wait()
	if err := el.Close(); err != nil {
		t.Fatal(err)
	}
	seen := map[int64]bool{}
	n := 0
	if err := ReplayEvents(dir, func(ev Event) error {
		n++
		if seen[ev.Seq] {
			t.Errorf("Seq 重复: %d", ev.Seq)
		}
		seen[ev.Seq] = true
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if n != goroutines*per {
		t.Fatalf("应落盘 %d 条，得到 %d", goroutines*per, n)
	}
}

// R03-2：flush 失败必须暴露（Close 返回首个 IO 错误、Healthy=false），
// 不得 Dropped==0 且 Close==nil 而事件全滞留缓冲。
func TestEventLogFlushFailurePropagates(t *testing.T) {
	dir := t.TempDir()
	el, _ := NewEventLog(dir, EventLogOptions{ChanSize: 64, ShardLines: 1000})
	el.openShard = func(path string) (shardWriter, error) {
		return &failingShardWriter{}, nil
	}
	for i := 0; i < 5; i++ {
		el.Emit(Event{T: "conf", Logical: "r:a:1"})
	}
	time.Sleep(150 * time.Millisecond)
	if el.Healthy() {
		t.Fatal("flush 失败后 Healthy 必须为假")
	}
	if err := el.Close(); err == nil {
		t.Fatal("flush 失败必须传播到 Close 返回值")
	}
}

func TestEventLogShardCreateFailurePropagates(t *testing.T) {
	dir := t.TempDir()
	el, _ := NewEventLog(dir, EventLogOptions{ChanSize: 64, ShardLines: 1000})
	el.openShard = func(path string) (shardWriter, error) {
		return nil, fmt.Errorf("injected: no space")
	}
	el.Emit(Event{T: "conf", Logical: "r:a:1"})
	time.Sleep(150 * time.Millisecond)
	if el.Healthy() {
		t.Fatal("分片创建失败后 Healthy 必须为假")
	}
	if err := el.Close(); err == nil {
		t.Fatal("分片创建失败必须传播到 Close")
	}
}

// R03-4：分片回放按数字序（字符串序会把 events-10000 排到 events-9999 之前）。
func TestEventLogShardNumericOrder(t *testing.T) {
	dir := t.TempDir()
	writeShard := func(name, lid string) {
		line, _ := json.Marshal(Event{Seq: 1, T: EvSched, Logical: lid})
		if err := os.WriteFile(filepath.Join(dir, name), append(line, '\n'), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	writeShard("events-9999.jsonl", "first-shard")
	writeShard("events-10000.jsonl", "second-shard")
	var order []string
	if err := ReplayEvents(dir, func(ev Event) error {
		order = append(order, ev.Logical)
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if len(order) != 2 || order[0] != "first-shard" || order[1] != "second-shard" {
		t.Fatalf("回放必须按分片数字序: %v", order)
	}
}

// 注入用分片 writer：Write 成功、Flush 失败。
type failingShardWriter struct{}

func (w *failingShardWriter) Write(p []byte) (int, error) { return len(p), nil }
func (w *failingShardWriter) Flush() error               { return fmt.Errorf("injected: flush failed") }
func (w *failingShardWriter) Close() error               { return nil }
