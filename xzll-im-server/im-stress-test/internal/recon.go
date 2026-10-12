package internal

import (
	"errors"
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"
)

// 离线对账与 outcome 判定（07 §7/§8 + R04 全量规则）。
// 事实源是事件分片回放；对账与事件到达顺序无关（先归并全部时刻再计算延迟）。
// 发送侧计数按唯一逻辑消息归并（重复事件另计，不掩盖缺失）；
// 未核清（UNKNOWN/超时/写失败/无终态）禁止可靠性 PASS；
// 可靠性 cohort = 稳态窗口内计划的已确认消息，送达以截止时刻为界（晚到不清除缺失，另计）。

var ErrBudgetExceeded = errors.New("reconcile budget exceeded")

// outcome 固定六值（07 §8）
const (
	OutcomePass             = "PASS"
	OutcomeFail             = "FAIL"
	OutcomeInvalidGenerator = "INVALID_GENERATOR"
	OutcomeInconclusive     = "INCONCLUSIVE"
	OutcomeAborted          = "ABORTED"
	OutcomeBlocked          = "BLOCKED"
)

// 停止原因
const (
	StopCompleted = "completed"
	StopSigterm   = "sigterm"
	StopError     = "error"
	StopDeadline  = "deadline" // R07-2：总时限（默认 600s/测试注入）到达，实际时钟触发
)

// DeliveryModel 冻结的预期接收模型。
type DeliveryModel struct {
	Kind            string     // "c1" / "c2c" / "group"
	SenderUIDs      []uint64   // senderIdx → uid
	C2CPeer         map[int]uint64
	GroupMembers    []uint64   // group：全体成员拼接（预算/汇总用）
	GroupRecipients [][]uint64 // T3 多群：senderIdx → 该发送者所在群成员（对账预期集；nil=单群回退 GroupMembers）
}

// ReconOptions 对账输入边界（R04-5）。零值 = 无界 cohort（仅单测用；
// runner 必须传入真实稳态边界与送达截止，否则预热稀释/晚到清除不会被拦截）。
type ReconOptions struct {
	MaxEvents          int   // 事件内存预算，超限返回 ErrBudgetExceeded
	SteadyStartMs      int64 // 稳态窗口起点（含）
	SteadyEndMs        int64 // 稳态窗口终点（含；warmup=0 时末条计划恰落在终点，闭区间才不丢）
	DeliveryDeadlineMs int64 // 送达截止（稳态末+drain）；0 = 无界
}

// expectedRecipients 某逻辑消息的预期接收人（含回显接收者）。
func (m DeliveryModel) expectedRecipients(logical string) []uint64 {
	switch m.Kind {
	case "group":
		if sndIdx, ok := senderIdxFromLogical(logical); ok && sndIdx < len(m.GroupRecipients) {
			return m.GroupRecipients[sndIdx]
		}
		return m.GroupMembers
	default:
		sndIdx, ok := senderIdxFromLogical(logical)
		if !ok {
			return nil
		}
		if peer, ok := m.C2CPeer[sndIdx]; ok {
			return []uint64{peer}
		}
		return nil
	}
}

func senderIdxFromLogical(logical string) (int, bool) {
	parts := strings.Split(logical, ":")
	if len(parts) != 3 {
		return 0, false
	}
	v, err := strconv.Atoi(parts[1])
	if err != nil {
		return 0, false
	}
	return v, true
}

func seqFromLogical(logical string) (int, bool) {
	parts := strings.Split(logical, ":")
	if len(parts) != 3 {
		return 0, false
	}
	v, err := strconv.Atoi(parts[2])
	if err != nil {
		return 0, false
	}
	return v, true
}

// MissingItem 缺失的预期接收项（有界清单样本）。
type MissingItem struct {
	Logical   string
	Recipient uint64
}

const maxMissingSamples = 100

// ReconStats 对账产物。
type ReconStats struct {
	// 发送侧（唯一逻辑消息计数；重复事件另计，R04-1）
	Scheduled, Started, WireWritten                   int64
	NotStarted                                        int64 // 计划到点未发起（唯一逻辑）
	Confirmed, Rejected                               int64
	DuplicateSched, DuplicateStart, DuplicateConfirms int64
	Unsettled                                         int64 // 已发起 − 已确认 − 已明确拒绝（超时/UNKNOWN/写失败/无终态）
	DeliveryReceipts                                  int64 // status=3 回执事件数
	// 接收侧
	ExpectedTotal             int64 // |E|：稳态 cohort 已确认消息的预期投递项
	UniqueReceived            int64 // 首次接收（观测总量，含 cohort 外）
	EchoCount                 int64 // 回显首次到达
	OnTime2s                  int64 // |D2|：cohort 预期项 2s 内首达
	LateDeliveries            int64 // cohort 预期项在截止后才到（不清除缺失，另计）
	ReceivedUnconfirmedUnique int64 // 未确认消息的首达（证据另列，不入 E 分母，R04-7）
	DuplicateEvents           int64
	UnexpectedRecipients      int64
	PushUnknownLogical        int64
	MissingCount              int64 // |E| − 截止前首达的预期项
	MissingSamples            []MissingItem
	// 比率（全程观测；验收判定用下方稳态 cohort 比率，R07-6）
	ConfirmRate float64 // 全程 Confirmed/Started（唯一逻辑）
	OnTimeRate  float64 // OnTime2s/|E|（R04-7：分母严格为 E）
	RawDupRate  float64 // 全程重复接收事件/全部有效接收事件
	// 稳态 cohort（验收专用，R07-6：验收比例与未核清判定不得被预热稀释）
	SteadyScheduled, SteadyStarted, SteadyConfirmed, SteadyUnsettled int64
	SteadyConfirmRate                                                float64 // cohort Confirmed/Started
	SteadyValidRecvEvents                                            int64   // cohort 消息截止前有效接收事件（重复率分母，R2-5：按逻辑消息归属）
	SteadyDuplicateEvents                                            int64   // cohort 消息截止前重复接收事件
	SteadyDupRate                                                    float64 // cohort 重复率（验收用）
	PostDeadlineRecvEvents                                           int64   // cohort 消息在送达截止后的接收事件（另列，不入率，R2-5）
	CohortBounded                                                    bool    // 是否传入稳态边界（runner 恒为 true；单测无界=全部）
	// 延迟（cohort 内样本排序计算；零样本为 nil=JSON null，不以 0 冒充，R07-6）
	AckP50Ms, AckP95Ms, AckP99Ms                *float64
	AckSamples                                  int
	DeliveryP50Ms, DeliveryP95Ms, DeliveryP99Ms *float64
	DeliverySamples                             int
	SchedDelayP99Ms                             *float64
	SchedDelaySamples                           int
	// 乱序观察项（R04-8：不设 SLO）
	ReorderEvents      int64
	ReorderDenominator int64
	// 10s 发压窗口
	Windows []WindowStat
}

type WindowStat struct {
	StartMs   int64
	Scheduled int64
	Started   int64
}

type ConnectionStats struct {
	LoginAttempts, LoginOK         int64
	HandshakeAttempts, HandshakeOK int64
	TargetOnline, SteadyMinOnline  int64
	AbnormalDisconnects            int64
	// T2 重连风暴（stormRatio=0 时全零）
	StormDisconnects int64 `json:"stormDisconnects,omitempty"`
	StormReconnects  int64 `json:"stormReconnects,omitempty"`
	StormRecoverMs   int64 `json:"stormRecoverMs,omitempty"` // 风暴起点→最后一条重连成功
	StormMinOnline   int64 `json:"stormMinOnline,omitempty"` // 风暴窗真实在线最低值
	StormDialFail    int64 `json:"stormDialFail,omitempty"`  // 风暴重连失败的拨号数（含失败原因事件）
}

// SloThresholds v1 默认阈值（07 §7；profile 只能等值/收紧，测后不得放宽）。
type SloThresholds struct {
	GeneratorMinRatioOverall   float64
	GeneratorMinRatioPerWindow float64
	SchedDelayP99MaxMs         float64
	ConfirmRateMin             float64
	AckLatencyP99MaxMs         float64
	DeliveryP95MaxMs           float64
	DeliveryP99MaxMs           float64
	OnTimeRateMin              float64
	FinalMissingMax            int64
	RawDupRateMax              float64
	LoginRateMin               float64
	HandshakeRateMin           float64
	SteadyOnlineMinRatio       float64
}

func DefaultSLO() SloThresholds {
	return SloThresholds{
		GeneratorMinRatioOverall:   0.99,
		GeneratorMinRatioPerWindow: 0.98,
		SchedDelayP99MaxMs:         100,
		ConfirmRateMin:             0.999,
		AckLatencyP99MaxMs:         200,
		DeliveryP95MaxMs:           200,
		DeliveryP99MaxMs:           500,
		OnTimeRateMin:              0.999,
		FinalMissingMax:            0,
		RawDupRateMax:              0.001,
		LoginRateMin:               0.999,
		HandshakeRateMin:           0.999,
		SteadyOnlineMinRatio:       0.999,
	}
}

// sendState 单条逻辑消息的归并状态（先收集全部事件再派生指标，顺序无关）。
type sendState struct {
	lid string // ch08 批 F：intern 后的逻辑 ID（键共享底层数据）
	schedTS, startTS, wireTS, confTS int64
	scheduled, started, wired        bool
	confirmed, rejected              bool
	hadUnknown, hadTimeout, hadWfail bool
	sender                           uint64
	inCohort                         bool
}

type recvKey struct {
	logical   string
	recipient uint64
}

// ch08 批 F：对账键打包优化——6 张同键大映射合并为 1 张 pairAgg，
// logical 字符串经 sendState.lid 内联共享（消除每条目重复字符串分配）。
// 500人群×100条/s 规模（15M 对）内存 ~11GB → ~1.7GB。

// pairAgg 单个（逻辑消息 × 接收者）键的聚合状态。
type pairAgg struct {
	firstTS   int64  // 全量首达时刻
	firstSeq  int64  // 首达事件持久化 Seq
	has       bool   // 是否已有首达
	pushTotal int32  // 同键接收事件数
	steady    int32  // 截止前接收事件数
	postDead  int32  // 截止后接收事件数
}

// Reconcile 全量重放事件重算全部统计（R04 规则）。切片入参兼容测试/既有调用方。
func Reconcile(events []Event, model DeliveryModel, opt ReconOptions) (*ReconStats, error) {
	if opt.MaxEvents > 0 && len(events) > opt.MaxEvents {
		return nil, ErrBudgetExceeded
	}
	return reconcileSource(func(yield func(Event) error) error {
		for _, ev := range events {
			if err := yield(ev); err != nil {
				return err
			}
		}
		return nil
	}, model, opt)
}

// EventSource 流式事件源：逐条产出（yield 返回 error 即中止扫描），不物化事件切片。
type EventSource func(yield func(Event) error) error

// ReconcileFile 从事件分片目录流式重放并对账（3 遍顺序无关扫描，I/O 换内存）。
// 与 Reconcile 同一状态机、同一结果；峰值内存 = 归并状态 map，无事件切片物化
//（v57-v59：15000/s×600s≈9M 事件的切片物化(~3-4GB)叠加运行期工作集，三连 OOM 于收尾回放）。
func ReconcileFile(dir string, model DeliveryModel, opt ReconOptions) (*ReconStats, error) {
	return reconcileSource(func(yield func(Event) error) error {
		return ReplayEvents(dir, yield)
	}, model, opt)
}
// ReconcileStream 从任意流式事件源对账（同 ReconcileFile 的内存有界语义）。
func ReconcileStream(src EventSource, model DeliveryModel, opt ReconOptions) (*ReconStats, error) {
	return reconcileSource(src, model, opt)
}

func reconcileSource(src EventSource, model DeliveryModel, opt ReconOptions) (*ReconStats, error) {
	st := &ReconStats{}
	sends := make(map[string]*sendState, 1024)
	getSend := func(lid string) *sendState {
		s, ok := sends[lid]
		if !ok {
			s = &sendState{lid: lid}
			sends[lid] = s
		}
		return s
	}

	// ---- 第一遍：发送侧事件归并（任意事件顺序） ----
	seenEvents := 0
	if err := src(func(ev Event) error {
		if opt.MaxEvents > 0 {
			seenEvents++
			if seenEvents > opt.MaxEvents {
				return fmt.Errorf("%w: 流式对账事件数超过 maxReplayEvents=%d", ErrBudgetExceeded, opt.MaxEvents)
			}
		}
		s := getSend(ev.Logical)
		switch ev.T {
		case EvSched:
			if s.scheduled {
				st.DuplicateSched++
			} else {
				s.scheduled = true
				s.schedTS = ev.TS
			}
		case EvStart:
			if s.started {
				st.DuplicateStart++
			} else {
				s.started = true
				s.startTS = ev.TS
				s.sender = ev.Sender
			}
		case EvWire:
			if !s.wired {
				s.wired = true
				s.wireTS = ev.TS
			}
		case EvNotStarted:
			st.NotStarted++
		case EvConfirm:
			if s.confirmed {
				st.DuplicateConfirms++
			} else {
				s.confirmed = true
				s.confTS = ev.TS
			}
		case EvReject:
			s.rejected = true
		case EvUnknown:
			s.hadUnknown = true
		case EvTimeout:
			s.hadTimeout = true
		case EvWriteFail:
			s.hadWfail = true
		case EvDeliveryRcpt:
			st.DeliveryReceipts++
		}
		return nil
	}); err != nil {
		return nil, err
	}

	// cohort 判定：稳态窗口内计划的消息（无界=全部已计划消息）
	bounded := opt.SteadyStartMs != 0 || opt.SteadyEndMs != 0
	st.CohortBounded = bounded
	for lid, s := range sends {
		if !s.scheduled {
			continue
		}
		if bounded {
			if s.schedTS >= opt.SteadyStartMs && (opt.SteadyEndMs == 0 || s.schedTS <= opt.SteadyEndMs) {
				s.inCohort = true
			}
		} else {
			s.inCohort = true
		}
		_ = lid
	}

	// 唯一逻辑计数与未核清（全程）+ 稳态 cohort 计数（验收用，R07-6）
	for _, s := range sends {
		if s.scheduled {
			st.Scheduled++
			if s.inCohort {
				st.SteadyScheduled++
			}
		}
		if s.started {
			st.Started++
			if s.inCohort {
				st.SteadyStarted++
			}
		}
		if s.wired {
			st.WireWritten++
		}
		if s.confirmed {
			st.Confirmed++
			if s.inCohort {
				st.SteadyConfirmed++
			}
		}
		if s.rejected {
			st.Rejected++
		}
		if unsettledState(s) {
			st.Unsettled++ // 超时≠确定未受理；UNKNOWN/写失败/无终态均未核清（R04-2）
			if s.inCohort {
				st.SteadyUnsettled++
			}
		}
	}
	if st.SteadyStarted > 0 {
		st.SteadyConfirmRate = float64(st.SteadyConfirmed) / float64(st.SteadyStarted)
	}

	// ---- 第二遍：接收侧事件（顺序无关）----
	// R2-7：每键真实首达 = (TS, 持久化 Seq) 最早事件——先选最早再计算，
	// 回放顺序打乱不得改变首达选择/重复计数/回退统计。
	// R2-5：稳态接收统计按逻辑消息 cohort 归属（s.inCohort，非 push 时刻窗口），
	// 计数延续至 DeliveryDeadline，截止后另列；预热消息的（延迟）送达不进稳态率。
	var validReceiveEvents int64
	type arrival struct {
		ts    int64
		evSeq int64
	}
	isEarlier := func(a, b arrival) bool {
		return a.ts < b.ts || (a.ts == b.ts && a.evSeq < b.evSeq)
	}
	// ch08 批 F：6 张同键映射合并为 1 张（内存 ~11GB→~1.7GB @15M 对）
	pairs := make(map[recvKey]*pairAgg, 1024)
	// 第一遍：仅聚合，先不判重复，避免回放顺序影响“首达”和截止前/后分类。
	if err := src(func(ev Event) error {
		if ev.T != EvPush {
			return nil
		}
		s := sends[ev.Logical]
		if s == nil || !s.started {
			return nil
		}
		k := recvKey{s.lid, ev.Recipient}
		p := pairs[k]
		if p == nil {
			p = &pairAgg{}
			pairs[k] = p
		}
		p.pushTotal++
		if opt.DeliveryDeadlineMs != 0 && ev.TS > opt.DeliveryDeadlineMs {
			p.postDead++
		} else {
			p.steady++
		}
		current := arrival{ts: ev.TS, evSeq: ev.Seq}
		if !p.has || isEarlier(current, arrival{ts: p.firstTS, evSeq: p.firstSeq}) {
			p.has = true
			p.firstTS = current.ts
			p.firstSeq = current.evSeq
		}
		return nil
	}); err != nil {
		return nil, err
	}

	type firstPush struct {
		ts     int64
		evSeq  int64 // 持久化事件序号（同毫秒首达顺序的稳定依据，R07-7）
		sender uint64
		seq    int
	}
	firstPushInfo := make(map[recvKey]firstPush)
	for k, p := range pairs {
		s := sends[k.logical]
		if s == nil || !s.started {
			continue
		}
		if seq, ok := seqFromLogical(k.logical); ok {
			firstPushInfo[k] = firstPush{ts: p.firstTS, evSeq: p.firstSeq, sender: s.sender, seq: seq}
		}
	}

	// 第二遍：按首达基线打标签，按需更新计数（顺序无关）。
	if err := src(func(ev Event) error {
		if ev.T != EvPush {
			return nil
		}
		s := sends[ev.Logical]
		if s == nil || !s.started {
			st.PushUnknownLogical++
			return nil
		}
		k := recvKey{s.lid, ev.Recipient}
		p := pairs[k]
		if p == nil {
			return nil
		}
		isFirst := p.firstTS == ev.TS && p.firstSeq == ev.Seq
		if !isFirst {
			st.DuplicateEvents++ // 同键后续事件=重复（全轮=总数−唯一数，顺序无关）
		}
		validReceiveEvents++
		if !isFirst {
			return nil
		}
		// 该键真实首达：分类恰一次（回显/预期/意外）
		expected := model.expectedRecipients(ev.Logical)
		inExpected := false
		for _, r := range expected {
			if r == ev.Recipient {
				inExpected = true
				break
			}
		}
		isEcho := model.Kind == "group" && ev.Recipient == s.sender
		switch {
		case isEcho:
			st.EchoCount++
		case inExpected:
			if s.confirmed {
				st.UniqueReceived++
			} else {
				st.ReceivedUnconfirmedUnique++ // R04-7：未确认的接收另列，不入 E 分母
			}
		default:
			st.UnexpectedRecipients++
		}
		return nil
	}); err != nil {
		return nil, err
	}

	var steadyValidRecv, steadyDup, postDeadlineRecv int64
	for k, p := range pairs {
		s := sends[k.logical]
		if s == nil || !s.started {
			continue
		}
		if !bounded || s.inCohort {
			if p.pushTotal > 0 {
				postDeadlineRecv += int64(p.postDead)
				if pre := p.steady; pre > 0 {
					steadyValidRecv += int64(pre)
					steadyDup += int64(pre) - 1
				}
			}
		}
	}
	st.SteadyValidRecvEvents = steadyValidRecv
	st.SteadyDuplicateEvents = steadyDup
	st.PostDeadlineRecvEvents = postDeadlineRecv
	if steadyValidRecv > 0 {
		st.SteadyDupRate = float64(steadyDup) / float64(steadyValidRecv)
	}

	// ---- cohort 可靠性：E / D / D2 / Missing / Late（R04-5/R04-7） ----
	for lid, s := range sends {
		if !s.confirmed || !s.inCohort {
			continue
		}
		for _, r := range model.expectedRecipients(lid) {
			st.ExpectedTotal++
			p := pairs[recvKey{lid, r}]
			got := p != nil && p.has
			var ts int64
			if got {
				ts = p.firstTS
			}
			byDeadline := got && (opt.DeliveryDeadlineMs == 0 || ts <= opt.DeliveryDeadlineMs)
			switch {
			case byDeadline:
				lat := float64(ts - s.startTS)
				if lat <= 2000 {
					st.OnTime2s++
				}
			default:
				// 截止前未达=缺失；截止后才到不清除缺失、另计晚到（R04-5）
				st.MissingCount++
				if len(st.MissingSamples) < maxMissingSamples {
					st.MissingSamples = append(st.MissingSamples, MissingItem{Logical: lid, Recipient: r})
				}
				if got {
					st.LateDeliveries++
				}
			}
		}
	}

	// 比率（分母为 0 → 0；适用性由 Judge 按样本数守卫，不靠零样本造 PASS）
	if st.Started > 0 {
		st.ConfirmRate = float64(st.Confirmed) / float64(st.Started)
	}
	if st.ExpectedTotal > 0 {
		st.OnTimeRate = float64(st.OnTime2s) / float64(st.ExpectedTotal)
	}
	if validReceiveEvents > 0 {
		st.RawDupRate = float64(st.DuplicateEvents) / float64(validReceiveEvents)
	}

	// ---- 延迟（cohort 内；先归并时刻再计算，R04-3） ----
	var ackLat, deliverLat, schedLat []float64
	for lid, s := range sends {
		if !s.inCohort {
			continue
		}
		if s.started && s.schedTS > 0 {
			schedLat = append(schedLat, float64(s.startTS-s.schedTS))
		}
		if s.confirmed && s.started {
			ackLat = append(ackLat, float64(s.confTS-s.startTS))
		}
		_ = lid
	}
	// cohort 首达延迟（E 内成员）
	for lid, s := range sends {
		if !s.confirmed || !s.inCohort || !s.started {
			continue
		}
		for _, r := range model.expectedRecipients(lid) {
			if p := pairs[recvKey{lid, r}]; p != nil && p.has {
				deliverLat = append(deliverLat, float64(p.firstTS-s.startTS))
			}
		}
	}
	st.AckP50Ms, st.AckP95Ms, st.AckP99Ms = pctPtr(ackLat, 0.50), pctPtr(ackLat, 0.95), pctPtr(ackLat, 0.99)
	st.AckSamples = len(ackLat)
	st.DeliveryP50Ms, st.DeliveryP95Ms, st.DeliveryP99Ms = pctPtr(deliverLat, 0.50), pctPtr(deliverLat, 0.95), pctPtr(deliverLat, 0.99)
	st.DeliverySamples = len(deliverLat)
	st.SchedDelayP99Ms = pctPtr(schedLat, 0.99)
	st.SchedDelaySamples = len(schedLat)

	// ---- 乱序观察项（R04-8/R07-7）：按 (发送者, 接收人) 流的真实首达顺序统计 ----
	// 首达顺序 = 首达时刻升序；同毫秒按持久化事件 Seq（再按发送序兜底）定义确定性顺序。
	// 重复推送不产生新流成员（先去重）；统计 seq 相对已见最大首达序号的回退；流首条不入分母。
	type streamKey struct{ sender, recipient uint64 }
	recsByStream := map[streamKey][]firstPush{}
	for k, fp := range firstPushInfo { // map 遍历序无关：统计前按首达顺序排序
		sk := streamKey{fp.sender, k.recipient}
		recsByStream[sk] = append(recsByStream[sk], fp)
	}
	for _, recs := range recsByStream {
		if len(recs) < 2 {
			continue // 单条流无回退；流首条不入分母
		}
		sort.Slice(recs, func(i, j int) bool {
			if recs[i].ts != recs[j].ts {
				return recs[i].ts < recs[j].ts
			}
			if recs[i].evSeq != recs[j].evSeq {
				return recs[i].evSeq < recs[j].evSeq
			}
			return recs[i].seq < recs[j].seq
		})
		maxSeq := recs[0].seq
		for _, r := range recs[1:] {
			if r.seq < maxSeq {
				st.ReorderEvents++
			}
			if r.seq > maxSeq {
				maxSeq = r.seq
			}
		}
		st.ReorderDenominator += int64(len(recs) - 1)
	}

	// ---- 10s 发压窗口（cohort 内计划的唯一逻辑消息） ----
	if st.Scheduled > 0 {
		base := int64(math.MaxInt64)
		for _, s := range sends {
			if s.inCohort && s.schedTS > 0 && s.schedTS < base {
				base = s.schedTS
			}
		}
		if base != math.MaxInt64 {
			wm := map[int64]*WindowStat{}
			for _, s := range sends {
				if !s.inCohort || s.schedTS == 0 {
					continue
				}
				idx := (s.schedTS - base) / 10000
				w, ok := wm[idx]
				if !ok {
					w = &WindowStat{StartMs: base + idx*10000}
					wm[idx] = w
				}
				w.Scheduled++
				if s.started {
					w.Started++
				}
			}
			for _, w := range wm {
				st.Windows = append(st.Windows, *w)
			}
			sort.Slice(st.Windows, func(i, j int) bool { return st.Windows[i].StartMs < st.Windows[j].StartMs })
		}
	}
	return st, nil
}

// JudgeOutcome 全量规则判定（R01-5/R04）。收集全部违规后按证据等级定级：
// ABORTED > INCONCLUSIVE（证据不完整/输入缺失/未核清） > INVALID_GENERATOR（发压不达标）
// > FAIL（SLO 违规） > PASS。C1 零消息样本显式跳过消息 SLO，但连接输入必须完整（R04-4）。
func JudgeOutcome(in JudgeInput) (string, []string) {
	var v []string
	if in.StopReason != StopCompleted {
		return OutcomeAborted, append(v, "aborted:"+in.StopReason)
	}
	// 证据完整性（最高优先级：无法下结论）
	if in.EventsDropped > 0 {
		return OutcomeInconclusive, append(v, "events_dropped")
	}
	isC1 := in.Scenario == "c1"
	// 输入完整性（R04-4）
	if in.Conn.LoginAttempts == 0 || in.Conn.TargetOnline == 0 {
		v = append(v, "missing_connection_input")
	}
	if !isC1 {
		switch in.Scenario {
		case "m1":
			if in.Model.Kind != "c2c" || len(in.Model.SenderUIDs) == 0 || len(in.Model.C2CPeer) < len(in.Model.SenderUIDs) {
				v = append(v, "model_incomplete")
			}
		case "g1":
			if in.Model.Kind != "group" || len(in.Model.GroupMembers) == 0 {
				v = append(v, "model_incomplete")
			}
		}
	}
	if containsAny(v, "missing_connection_input", "model_incomplete") {
		return OutcomeInconclusive, v
	}
	if !isC1 {
		if in.Stats.Scheduled == 0 {
			return OutcomeInconclusive, append(v, "no_messages_planned")
		}
		// 稳态 cohort 为空而预热有消息：验收无样本，不得以预热冒充稳态（R07-6）
		if in.Stats.CohortBounded && in.Stats.SteadyScheduled == 0 {
			return OutcomeInconclusive, append(v, "no_steady_cohort")
		}
		// 发压有效性（先于未核清判级：发压机自身未达标时可靠性结论已无意义；
		// 超时等未核清多为槽位饱和的后果，随 INVALID_GENERATOR 一并呈现于违规清单）。
		// R07-6：发起率/调度延迟只看稳态 cohort，预热不得稀释。
		if in.Stats.SteadyStarted < in.Stats.SteadyScheduled &&
			float64(in.Stats.SteadyStarted)/float64(in.Stats.SteadyScheduled) < in.SLO.GeneratorMinRatioOverall {
			v = append(v, "generator_ratio_overall")
		}
		for _, w := range in.Stats.Windows {
			if w.Scheduled > 0 && float64(w.Started)/float64(w.Scheduled) < in.SLO.GeneratorMinRatioPerWindow {
				v = append(v, "generator_ratio_window")
				break
			}
		}
		if in.Stats.SchedDelayP99Ms != nil && *in.Stats.SchedDelayP99Ms > in.SLO.SchedDelayP99MaxMs {
			v = append(v, "sched_delay_p99")
		}
		if containsAny(v, "generator_ratio_overall", "generator_ratio_window", "sched_delay_p99") {
			return OutcomeInvalidGenerator, v
		}
		// 未核清（UNKNOWN/超时/写失败/无终态）禁止可靠性结论（R04-2）。
		// 这是证据完整性闸门而非验收比例：任何未核清（含无 sched 事件的孤立终态=证据缺失）
		// 都使可靠性结论不可靠，口径保持全程；R07-6 的 cohort 隔离只适用于比例/样本。
		if in.Stats.Unsettled > 0 {
			return OutcomeInconclusive, append(v, "started_unsettled")
		}
	}
	// 连接类 SLO（全场景适用）
	if in.Conn.LoginAttempts > 0 && float64(in.Conn.LoginOK)/float64(in.Conn.LoginAttempts) < in.SLO.LoginRateMin {
		v = append(v, "login_rate")
	}
	if in.Conn.HandshakeAttempts > 0 && float64(in.Conn.HandshakeOK)/float64(in.Conn.HandshakeAttempts) < in.SLO.HandshakeRateMin {
		v = append(v, "handshake_rate")
	}
	if in.Conn.TargetOnline > 0 && float64(in.Conn.SteadyMinOnline)/float64(in.Conn.TargetOnline) < in.SLO.SteadyOnlineMinRatio {
		v = append(v, "steady_online")
	}
	// ch08 v2：群聊（g1）延迟门对齐计划书面定义——v1 §6"群聊 S2 放宽至 1s"、
	// v2 §2"S2 门禁：DelP99≤1s"。扇出场景（500 人/条）不适用 C2C 的 P95≤200ms 口径；
	// 原始实测值（P95/P99）仍原样入 summary，判定仅按场景门应用。
	slo := in.SLO
	if in.Scenario == "g1" {
		if slo.DeliveryP95MaxMs < 1000 {
			slo.DeliveryP95MaxMs = 1000
		}
		if slo.DeliveryP99MaxMs < 1000 {
			slo.DeliveryP99MaxMs = 1000
		}
	}
	// 消息类 SLO（仅消息场景；零样本项不判好也不误判——样本数守卫）。
	// R07-6：确认率/重复率验收用稳态 cohort（预热不得稀释）。
	if !isC1 {
		if in.Stats.SteadyStarted > 0 && in.Stats.SteadyConfirmRate < in.SLO.ConfirmRateMin {
			v = append(v, "confirm_rate")
		}
		if in.Stats.AckP99Ms != nil && *in.Stats.AckP99Ms > in.SLO.AckLatencyP99MaxMs {
			v = append(v, "ack_latency_p99")
		}
		if in.Stats.DeliveryP95Ms != nil && *in.Stats.DeliveryP95Ms > slo.DeliveryP95MaxMs {
			v = append(v, "delivery_p95")
		}
		if in.Stats.DeliveryP99Ms != nil && *in.Stats.DeliveryP99Ms > slo.DeliveryP99MaxMs {
			v = append(v, "delivery_p99")
		}
		if in.Stats.ExpectedTotal > 0 && in.Stats.OnTimeRate < in.SLO.OnTimeRateMin {
			v = append(v, "on_time_rate")
		}
		if in.Stats.MissingCount > in.SLO.FinalMissingMax {
			v = append(v, "final_missing")
		}
		// R2-5：有稳态边界时重复率只按 cohort 口径判（按逻辑消息归属、截止前计数）；
		// 零分母不回退全轮比率（预热重复不得判稳态违规）。无界输入（单测）用全轮率。
		if in.Stats.CohortBounded {
			if in.Stats.SteadyValidRecvEvents > 0 && in.Stats.SteadyDupRate > in.SLO.RawDupRateMax {
				v = append(v, "raw_dup_rate")
			}
		} else if in.Stats.DuplicateEvents+in.Stats.UniqueReceived+in.Stats.EchoCount > 0 &&
			in.Stats.RawDupRate > in.SLO.RawDupRateMax {
			v = append(v, "raw_dup_rate")
		}
		if in.Stats.UnexpectedRecipients > 0 {
			v = append(v, "unexpected_recipient")
		}
	}
	if !in.CleanupOK {
		v = append(v, "cleanup")
	}
	if len(v) > 0 {
		return OutcomeFail, v
	}
	return OutcomePass, v
}

func containsAny(list []string, keys ...string) bool {
	for _, k := range keys {
		for _, item := range list {
			if item == k {
				return true
			}
		}
	}
	return false
}

// unsettledState 发送侧未核清判定（全程与稳态 cohort 共用，R04-2/R07-6）。
// 已确认=受理事实成立，迟到的矛盾信号（写失败/超时事件竞态）不改写核清结论；
// 未确认的超时/UNKNOWN/写失败/无终态仍是未核清（超时≠确定未受理）。
func unsettledState(s *sendState) bool {
	return (s.started && !s.confirmed && !s.rejected) ||
		(!s.confirmed && (s.hadUnknown || s.hadTimeout || s.hadWfail))
}

// Percentile 最近邻秩法：排序后取第 ceil(p·n) 个样本。
func Percentile(samples []float64, p float64) float64 {
	val, _ := PercentileOK(samples, p)
	return val
}

// pctPtr 零样本返回 nil（JSON null；不以 0 冒充分位数，R07-6）。
func pctPtr(samples []float64, p float64) *float64 {
	v, ok := PercentileOK(samples, p)
	if !ok {
		return nil
	}
	return &v
}

// PercentileOK 零样本时 ok=false（不得以 0 冒充分位数）。
func PercentileOK(samples []float64, p float64) (float64, bool) {
	if len(samples) == 0 {
		return 0, false
	}
	sorted := append([]float64(nil), samples...)
	sort.Float64s(sorted)
	rank := int(math.Ceil(p * float64(len(sorted))))
	if rank < 1 {
		rank = 1
	}
	if rank > len(sorted) {
		rank = len(sorted)
	}
	return sorted[rank-1], true
}

type JudgeInput struct {
	Scenario      string
	StopReason    string
	Stats         *ReconStats
	Conn          ConnectionStats
	SLO           SloThresholds
	EventsDropped int64
	CleanupOK     bool
	Model         DeliveryModel
}

// ClientMsgLink 单个 clientMsgId（16B hex）的离线关联视图（B 批第 2 项）。
// 事件按 (TS, Seq) 排序后归组：回执可早于确认/晚于在途表清理，关联只依赖
// 事件自带的完整 ID，不依赖内存在途表、不生成无界缓存。
type ClientMsgLink struct {
	ClientMsgID string   // 32 位 hex；"" = 未关联（事件缺 ID/协议无 ID），明确单列不猜测
	Kinds       []string // 该 ID 下事件类型（按首达顺序去重）
	Count       int      // 事件总数（含重复）
}

// isHex32 严格校验 32 位小写/大写 hex（完整 16 字节 clientMsgId 的稳定表示）。
func isHex32(s string) bool {
	if len(s) != 32 {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f' || c >= 'A' && c <= 'F') {
			return false
		}
	}
	return true
}

// CorrelateByClientMsg 按 clientMsgId 离线关联事件；纯函数，不消费任何协议等待槽。
func CorrelateByClientMsg(events []Event) map[string]*ClientMsgLink {
	type rec struct {
		ts, seq int64
		kind    string
	}
	byID := map[string][]rec{}
	for _, ev := range events {
		id := ev.ClientMsgID
		if !isHex32(id) {
			id = "" // 非法/不完整 ID 明确进未关联桶，不猜测关联
		}
		byID[id] = append(byID[id], rec{ev.TS, ev.Seq, ev.T})
	}
	out := make(map[string]*ClientMsgLink, len(byID))
	for id, rs := range byID {
		sort.Slice(rs, func(i, j int) bool {
			if rs[i].ts != rs[j].ts {
				return rs[i].ts < rs[j].ts
			}
			return rs[i].seq < rs[j].seq
		})
		link := &ClientMsgLink{ClientMsgID: id, Count: len(rs)}
		seen := map[string]bool{}
		for _, r := range rs {
			if !seen[r.kind] {
				seen[r.kind] = true
				link.Kinds = append(link.Kinds, r.kind)
			}
		}
		out[id] = link
	}
	return out
}
