package internal

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strconv"
	"testing"

	"github.com/gorilla/websocket"
)

// ch08 批 E（G1/G2/G3）专测：/live 端点、outbox 背压、事件批量排空顺序。

// G1：/live 合并 Prometheus 计数与事件管道内部量，压测中可安全轮询。
func TestLiveEndpointSnapshot(t *testing.T) {
	mux := buildProfileMux()
	el, err := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 64})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = el.Close() }()
	col := NewCollector(el, 1024)
	SetLiveState(&LiveState{RunID: "run-live", Log: el, Col: col})
	col.Emit(Event{T: EvSched, TS: 1})
	srv := httptest.NewServer(mux)
	defer srv.Close()
	resp, err := http.Get(srv.URL + "/live")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("/live 应 200，得到 %d", resp.StatusCode)
	}
	var out map[string]interface{}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		t.Fatal(err)
	}
	if out["run_id"] != "run-live" {
		t.Fatalf("run_id=%v", out["run_id"])
	}
	ev, ok := out["events"].(map[string]interface{})
	if !ok {
		t.Fatalf("events 缺失：%v", out)
	}
	if ev["dropped"].(float64) != 0 {
		t.Fatalf("dropped 应 0，得到 %v", ev["dropped"])
	}
	if _, ok := ev["chan_depth"]; !ok {
		t.Fatal("chan_depth 缺失")
	}
	if _, ok := out["stress_profile_messages_scheduled_total"]; !ok {
		t.Fatal("Prometheus 计数未合并进 /live")
	}
}

// G2：outbox 满必须立即按写失败收口（不阻塞调用方、不丢终态事实）。
func TestOutboxFullResolvesWriteFailImmediately(t *testing.T) {
	f := newFakeNetConn(true) // 写阻塞：writer 卡在首帧，队列可填满
	u, _ := url.Parse("ws://fake.local/websocket?userId=2001")
	wconn, _, err := websocket.NewClient(f, u, nil, 1024, 1024)
	if err != nil {
		t.Fatal(err)
	}
	el, err := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 1024})
	if err != nil {
		t.Fatal(err)
	}
	col := NewCollector(el, 1024)
	defer func() { _ = col.Close() }()
	c := newWSClientWithConn(wconn, 2001)
	c.SetSink(col)
	t.Cleanup(c.Close)

	var rejected string
	// 首帧被 writer 取走并阻塞，其后 outboxCap-1 帧填满队列，再发的必须立即失败
	for i := 0; ; i++ {
		got := make(chan string, 1)
		c.SendC2CAsync(2002, "m"+strconv.Itoa(i), "runT:0:"+strconv.Itoa(i), 2*1000*1000*1000, func(r C2CSendResult) { got <- r.Outcome })
		select {
		case o := <-got:
			if o == "write_fail" {
				rejected = o // 立即终态（背压拒绝）
			}
		default:
			// 已入队（writer 阻塞中），属预期
		}
		if rejected != "" {
			break
		}
		if i > outboxCap+10 {
			t.Fatalf("队列填满后未立即拒绝发送")
		}
	}
	if rejected != "write_fail" {
		t.Fatalf("背压终态应 write_fail，得到 %s", rejected)
	}
}

// G3：批量排空保持 Seq 顺序且零丢失。
func TestEventBatchDrainOrderAndNoLoss(t *testing.T) {
	el, err := NewEventLog(t.TempDir(), EventLogOptions{ChanSize: 8192, ShardLines: 700})
	if err != nil {
		t.Fatal(err)
	}
	const n = 5000
	for i := 0; i < n; i++ {
		el.Emit(Event{T: EvSched, TS: int64(i), Logical: "runT:0:" + strconv.Itoa(i)})
	}
	if err := el.Close(); err != nil {
		t.Fatal(err)
	}
	if d := el.Dropped(); d != 0 {
		t.Fatalf("批量排空不得丢事件，dropped=%d", d)
	}
	last := int64(-1)
	count := 0
	if err := ReplayEvents(el.Dir(), func(ev Event) error {
		if ev.Seq <= last {
			t.Fatalf("Seq 顺序被破坏：%d 后出现 %d", last, ev.Seq)
		}
		last = ev.Seq
		count++
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if count != n {
		t.Fatalf("应回放 %d 条，得到 %d", n, count)
	}
	// 分片轮转：700 条/片 × 5000 条应产生多个分片且按序号衔接
	matches, _ := filepath.Glob(filepath.Join(el.Dir(), "events-*.jsonl"))
	if len(matches) < 7 {
		t.Fatalf("分片轮转应 ≥7 片，得到 %d", len(matches))
	}
}
