package dataprep

import (
	"encoding/json"
	"fmt"
	"os"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Runner 串行准备编排（低并发：单协程顺序执行）。
// 中断安全不变量（round 3）：
//   - 任何"可能被服务端生效"的 HTTP 写（注册/好友申请/建群）之前，先把 attempted
//     标记持久化；落盘失败立即停止，禁止下一次 HTTP 写入；
//   - 每轮运行对全部用户做真实登录核对 UID（不因历史布尔值跳过），好友/群状态
//     也必须经接口复核，不能只信 Done/Verified；
//   - "已存在"账号只有在 attempted 标记（本批已发起创建）存在且本批密码可登录时
//     才采纳续接；登录失败（无论业务拒绝还是网络失败）一律停止，不得当作
//     "明确不存在"再注册；
//   - 群恢复匹配必须同时核对成员集合、群名与 owner。
type Runner struct {
	in     *Input
	client *Client
	state  *BatchState
	logf   func(string, ...any)
	tokens map[int]string
}

// StopOutcome 无法唯一核实/明确失败时的停止信息（不盲目重复创建）。
type StopOutcome struct {
	Step   string `json:"step"`
	Reason string `json:"reason"`
}

func (s *StopOutcome) Error() string { return fmt.Sprintf("停止于 %s: %s", s.Step, s.Reason) }

// Run 执行完整准备流程；返回终止后的批次状态。任何停止均已在清单落盘（尽力）。
func Run(in *Input, allowedHosts []string, logf func(string, ...any)) (*BatchState, error) {
	// 路径结构校验先行（round2 P1）：默认模式缺 membersOut 等问题在任何 HTTP 前拒绝。
	if err := in.validatePaths(); err != nil {
		return nil, err
	}
	// accounts-only 上限在任何 HTTP 前拒绝（validate 只在文件加载路径生效；
	// Run 直调入参时也必须零 HTTP 拒绝 10001）。
	if in.Mode == ModeAccountsOnly && len(in.Users) > MaxUsersAccountsOnly {
		return nil, fmt.Errorf("accounts-only users 数量须在 [1,%d]，得到 %d（零 HTTP 拒绝）",
			MaxUsersAccountsOnly, len(in.Users))
	}
	key := os.Getenv(in.RegisterKeyEnv)
	if strings.TrimSpace(key) == "" {
		return nil, &PolicyError{Reason: fmt.Sprintf("环境变量 %s 未设置或为空（注册专用密钥只允许环境注入）", in.RegisterKeyEnv)}
	}
	if err := ValidateEndpoint(in.Endpoint, allowedHosts); err != nil {
		return nil, err
	}
	if err := ValidateEndpoint(in.RegisterEndpoint, allowedHosts); err != nil {
		return nil, &PolicyError{Reason: "注册源不合法: " + err.Error()}
	}
	client, err := NewClient(in.Endpoint, in.RegisterEndpoint, key, allowedHosts)
	if err != nil {
		return nil, err
	}
	state, err := LoadState(in.StateFile, in)
	if err != nil {
		return nil, err // 绑定不符：零 HTTP 拒绝
	}
	r := &Runner{in: in, client: client, state: state, logf: logf, tokens: map[int]string{}}

	if in.Mode == ModeAccountsOnly {
		// 仅账号模式（C1-10000）：8 worker + 全局 20 req/s（注册+登录共享限速），
		// journal 保证 attempted 先于任何 HTTP 写持久化；默认 10 人模式保持原串行语义。
		if err := r.registerAllAccountsOnly(); err != nil {
			return state, err
		}
		if err := WriteOutputs(in, state); err != nil {
			return state, err
		}
		logf("批次 %s 仅账号准备完成：%d 用户（UID 已逐一登录核对，无好友/群）", state.BatchID, len(state.Users))
		return state, nil
	}
	if err := r.registerAll(); err != nil {
		return state, err
	}
	if err := r.ensureFriendPair(); err != nil {
		return state, err
	}
	if err := r.ensureGroup(); err != nil {
		return state, err
	}
	if err := WriteOutputs(in, state); err != nil {
		return state, err
	}
	logf("批次 %s 准备完成：%d 用户、好友对 %s-%s、群 %s",
		state.BatchID, len(state.Users), state.FriendPair.UserA, state.FriendPair.UserB, state.Group.GroupID)
	return state, nil
}

// mustSave 持久化清单；失败 = 禁止后续 HTTP 写入（返回停止错误）。
func (r *Runner) mustSave(step string) error {
	if err := r.state.Save(r.in.StateFile); err != nil {
		return &StopOutcome{Step: step, Reason: "清单落盘失败，已禁止后续 HTTP 写入: " + err.Error()}
	}
	return nil
}

func (r *Runner) inputUser(i int) InputUser { return r.in.Users[i] }

// registerAll 阶段1+2：逐个注册 + 每轮全部真实登录核对 UID。
// 分支按【进入本次迭代时的旧状态】区分（B 批第 0 项）：
//   - conflicted：先前唯一 POST 已明确业务冲突 → 立即停止（不再调用、不得经登录采纳）；
//   - registered：真实登录核对（零注册调用）；
//   - 未决 attempted（上轮请求结果不明）：只经登录核验恢复（零注册调用）；
//     登录成功=采纳；登录失败（业务/网络）= 无法核实 → 停止
//     （任意登录业务错误不等同于"账号明确不存在"，绝不因此重试注册）；
//   - 从未 attempted：先落盘 attempted 再发起唯一 POST；本次任何明确业务冲突
//     （已存在）都停止并持久化 Conflicted（下次不再当"未决"采纳）；
//     传输层失败（网络不明）→ 登录成功可恢复，登录无法核实即停止（保持未决）。
func (r *Runner) registerAll() error {
	for i := range r.state.Users {
		u := &r.state.Users[i]
		iu := r.inputUser(i)
		switch {
		case u.Conflicted:
			return &StopOutcome{Step: "register:" + iu.Username,
				Reason: "先前唯一 POST 已明确业务冲突（已存在），需人工处置，不覆盖不复用"}
		case u.Registered:
			// 已注册：本分支只做每轮登录核对（零注册调用），见循环尾
		case u.Attempted:
			// 未决：只核实，零注册调用
			adopted, lerr := r.loginProbe(i)
			if !adopted {
				reason := "上轮注册结果未决且登录核实失败（不重复注册）"
				if lerr != nil && IsTransport(lerr) {
					reason = "上轮注册结果未决且登录核实因网络失败（保持未决，不重复注册）"
				}
				return &StopOutcome{Step: "register:" + iu.Username, Reason: reason}
			}
			if err := r.mustSave(fmt.Sprintf("state-save:undetermined-recover:%s", iu.Username)); err != nil {
				return err
			}
		default:
			// 从未 attempted：先落盘 attempted，再发起唯一 POST
			u.Attempted = true
			if err := r.mustSave(fmt.Sprintf("state-save:register-attempt:%s", iu.Username)); err != nil {
				return err
			}
			uid, err := r.client.Register(iu.Username, iu.Password, iu.Phone)
			switch {
			case err == nil:
				u.UID, u.Registered = uid, true
				r.logf("注册成功 %s", iu.Username)
			case IsBusiness(err) && strings.Contains(BusinessMsg(err), "已存在"):
				// 本次明确业务冲突：持久化并停止（不得经登录采纳、下次不得当未决）
				u.Conflicted = true
				if serr := r.mustSave(fmt.Sprintf("state-save:conflict:%s", iu.Username)); serr != nil {
					return serr
				}
				return &StopOutcome{Step: "register:" + iu.Username,
					Reason: "唯一 POST 明确业务冲突（已存在）：同账号先于本批存在，需人工处置"}
			case IsBusiness(err):
				return &StopOutcome{Step: "register:" + iu.Username, Reason: err.Error()}
			case IsTransport(err):
				// 网络不明：登录成功可恢复；登录无法核实就停止（保持未决，不重试注册）
				adopted, lerr := r.loginProbe(i)
				if !adopted {
					reason := "注册响应丢失且登录无法核实（保持未决，停止而非重复注册）"
					_ = lerr
					return &StopOutcome{Step: "register:" + iu.Username, Reason: reason}
				}
				if err := r.mustSave(fmt.Sprintf("state-save:transport-recover:%s", iu.Username)); err != nil {
					return err
				}
			default:
				return &StopOutcome{Step: "register:" + iu.Username, Reason: err.Error()}
			}
			if err := r.mustSave(fmt.Sprintf("state-save:register:%s", iu.Username)); err != nil {
				return err
			}
		}
		// 阶段2：每轮对每个用户真实登录核对 UID（不因 UIDVerified 跳过其中任何一人）
		if err := r.verifyLogin(i); err != nil {
			return err
		}
		if err := r.mustSave(fmt.Sprintf("state-save:login:%s", iu.Username)); err != nil {
			return err
		}
	}
	// UID 唯一性硬校验（LocalChannelManager 按 UID 替换旧连接 → 必须十人十 UID）
	seen := map[string]bool{}
	for i := range r.state.Users {
		uid := r.state.Users[i].UID
		if uid == "" || uid == "0" {
			return &StopOutcome{Step: "uid-check", Reason: fmt.Sprintf("%s UID 为空/零值", r.state.Users[i].Username)}
		}
		if seen[uid] {
			return &StopOutcome{Step: "uid-check", Reason: fmt.Sprintf("UID 重复: %s", uid)}
		}
		seen[uid] = true
	}
	return nil
}

// loginHTTP 纯 HTTP 登录（不含任何状态写入）；并发路径先经共享 limiter 再调用。
func (r *Runner) loginHTTP(i int) (string, string, error) {
	iu := r.inputUser(i)
	return r.client.Login(iu.Username, iu.Password)
}

// loginProbe 用本批凭据登录核实账号归属；成功采纳 JWT id 并标记已注册/已核验。
// 返回 (是否采纳, 登录错误)——调用方据错误类型决定停止或重试。
func (r *Runner) loginProbe(i int) (bool, error) {
	u := &r.state.Users[i]
	iu := r.inputUser(i)
	token, jwtUID, err := r.client.Login(iu.Username, iu.Password)
	if err != nil {
		r.logf("登录核实失败 %s", iu.Username)
		return false, err
	}
	if u.UID != "" && u.UID != jwtUID {
		return false, nil // 理论不可达；交由调用方停止
	}
	u.UID, u.Registered, u.UIDVerified = jwtUID, true, true
	r.tokens[i] = token
	r.logf("登录核实成功 %s（UID 续接）", iu.Username)
	return true, nil
}

// verifyLogin 正常登录核对 UID（每轮必跑）；失败/不一致即停止。
func (r *Runner) verifyLogin(i int) error {
	u := &r.state.Users[i]
	iu := r.inputUser(i)
	token, jwtUID, err := r.client.Login(iu.Username, iu.Password)
	if err != nil {
		return &StopOutcome{Step: "login:" + iu.Username, Reason: "登录失败: " + err.Error()}
	}
	if u.UID != "" && u.UID != jwtUID {
		return &StopOutcome{Step: "login:" + iu.Username,
			Reason: fmt.Sprintf("UID 不一致（记录 %s vs 登录 %s）", u.UID, jwtUID)}
	}
	u.UID, u.UIDVerified = jwtUID, true
	r.tokens[i] = token
	return nil
}

// ensureToken 惰性取 token（本轮内复用；缺失即真实登录）。
func (r *Runner) ensureToken(i int) (string, error) {
	if t, ok := r.tokens[i]; ok {
		return t, nil
	}
	if err := r.verifyLogin(i); err != nil {
		return "", err
	}
	return r.tokens[i], nil
}

// ensureFriendPair 阶段3：仅首两人一条好友关系（不建 45 对）。
// requestId 的唯一来源是接收者申请列表（send 响应 data=null 契约）；必须唯一命中。
func (r *Runner) ensureFriendPair() error {
	if len(r.state.Users) < 2 {
		return nil
	}
	fp := &r.state.FriendPair
	tokA, err := r.ensureToken(0)
	if err != nil {
		return err
	}
	tokB, err := r.ensureToken(1)
	if err != nil {
		return err
	}
	uidA, uidB := r.state.Users[0].UID, r.state.Users[1].UID

	fl, err := r.client.FriendList(tokA)
	if err != nil {
		return &StopOutcome{Step: "friend-list", Reason: err.Error()}
	}
	if !containsStr(fl, uidB) { // 接口复核（历史 Done 不豁免）
		// 先查接收者待处理申请（续接：上次发送可能已生效）
		reqID, err := r.resolvePendingRequest(tokB, uidA)
		if err != nil {
			return err
		}
		if reqID == "" {
			fp.Attempted = true // 写前持久化（发送可能被服务端生效）
			if err := r.mustSave("state-save:friend-attempt"); err != nil {
				return err
			}
			if serr := r.client.SendFriendRequest(tokA, uidB); serr != nil && !IsBusiness(serr) && !IsTransport(serr) {
				return &StopOutcome{Step: "friend-send", Reason: serr.Error()}
			}
			// 发送后/业务失败（如重复申请）都经申请列表唯一核实，不信任 data
			reqID, err = r.resolvePendingRequest(tokB, uidA)
			if err != nil {
				return err
			}
			if reqID == "" {
				return &StopOutcome{Step: "friend-send",
					Reason: "发送后仍无法从接收者申请列表唯一核实 requestId（停止，不盲目重发）"}
			}
		}
		if herr := r.client.HandleFriendRequest(tokB, reqID); herr != nil {
			return &StopOutcome{Step: "friend-handle", Reason: herr.Error()}
		}
		fl2, err := r.client.FriendList(tokA)
		if err != nil {
			return &StopOutcome{Step: "friend-list-verify", Reason: err.Error()}
		}
		if !containsStr(fl2, uidB) {
			return &StopOutcome{Step: "friend-verify", Reason: "同意后好友列表仍未包含对端"}
		}
	}
	if !fp.Done {
		fp.Done = true
		if err := r.mustSave("state-save:friend"); err != nil {
			return err
		}
		r.logf("好友关系核验通过 %s-%s", fp.UserA, fp.UserB)
	}
	return nil
}

// resolvePendingRequest 从接收者申请列表核实唯一待处理申请；0 或多命中都返回 ""。
func (r *Runner) resolvePendingRequest(recipientToken, fromUID string) (string, error) {
	ids, err := r.client.PendingFriendRequestsFrom(recipientToken, fromUID)
	if err != nil {
		return "", &StopOutcome{Step: "friend-request-list", Reason: err.Error()}
	}
	if len(ids) != 1 {
		return "", nil
	}
	return ids[0], nil
}

// ensureGroup 阶段4/5：建群（owner=users[0]，memberIds=其余 9 人）与成员集合核验。
// 每轮都经接口复核成员集合；创建前先持久化 attempted（防服务器建群后进程退出重复建群）；
// 恢复匹配同时核对成员集合、群名与 owner。
func (r *Runner) ensureGroup() error {
	g := &r.state.Group
	tokOwner, err := r.ensureToken(0)
	if err != nil {
		return err
	}
	expected := r.expectedUIDs()
	ownerUID := expected[0]

	if g.GroupID == "" {
		if g.Attempted {
			// 上次创建可能已生效：按成员集合+群名+owner 唯一匹配恢复
			gid, err := r.findGroupByMembers(tokOwner, ownerUID, expected)
			if err != nil {
				return err
			}
			if gid == "" {
				return &StopOutcome{Step: "group-adopt",
					Reason: "上次建群结果不明且无法按成员集合/群名/owner 唯一核实（不重复建群）"}
			}
			g.GroupID = gid
			r.logf("群续接采纳 groupId=%s", gid)
		} else {
			g.Attempted = true // 写前持久化：服务器可能已建群
			if err := r.mustSave("state-save:group-attempt"); err != nil {
				return err
			}
			gid, cerr := r.client.CreateGroup(tokOwner, g.Name, expected[1:])
			if cerr != nil {
				if !IsTransport(cerr) {
					return &StopOutcome{Step: "group-create", Reason: cerr.Error()}
				}
				// 响应丢失：立即按成员集合唯一匹配续接
				gid2, aerr := r.findGroupByMembers(tokOwner, ownerUID, expected)
				if aerr != nil {
					return aerr
				}
				if gid2 == "" {
					return &StopOutcome{Step: "group-create",
						Reason: "建群响应丢失且无法唯一核实（清单已持久化，下次运行续接）"}
				}
				g.GroupID = gid2
				r.logf("群响应丢失后续接采纳 groupId=%s", gid2)
			} else {
				g.GroupID = gid
			}
		}
		if err := r.mustSave("state-save:group"); err != nil {
			return err
		}
	}
	// 成员集合接口复核（历史 Verified 不豁免）
	members, err := r.client.GroupMembers(tokOwner, g.GroupID)
	if err != nil {
		return &StopOutcome{Step: "group-members", Reason: err.Error()}
	}
	if diff := setDiff(members, expected); diff != "" {
		return &StopOutcome{Step: "group-verify", Reason: "成员集合不符（不重建群）: " + diff}
	}
	if !g.Verified {
		g.Verified = true
		if err := r.mustSave("state-save:group-verified"); err != nil {
			return err
		}
		r.logf("群成员核验通过 groupId=%s（%d 人）", g.GroupID, len(expected))
	}
	return nil
}

// findGroupByMembers 在群主群列表中按 (成员集合, 群名, owner) 唯一匹配；
// 0 或多命中返回 ""（无法唯一核实 → 停止）。
func (r *Runner) findGroupByMembers(ownerToken, ownerUID string, expected []string) (string, error) {
	groups, err := r.client.GroupList(ownerToken)
	if err != nil {
		return "", &StopOutcome{Step: "group-list", Reason: err.Error()}
	}
	found := ""
	matches := 0
	for _, gi := range groups {
		if gi.GroupName != r.state.Group.Name || gi.OwnerID != ownerUID {
			continue
		}
		ms, err := r.client.GroupMembers(ownerToken, gi.GroupID)
		if err != nil {
			if IsTransport(err) {
				return "", &StopOutcome{Step: "group-list", Reason: err.Error()}
			}
			continue // 单个群查询业务失败（如已解散）跳过
		}
		if setEqual(ms, expected) {
			matches++
			found = gi.GroupID
		}
	}
	if matches != 1 {
		return "", nil
	}
	return found, nil
}

func (r *Runner) expectedUIDs() []string {
	uids := make([]string, 0, len(r.state.Users))
	for i := range r.state.Users {
		uids = append(uids, r.state.Users[i].UID)
	}
	return uids
}

func containsStr(list []string, s string) bool {
	for _, v := range list {
		if v == s {
			return true
		}
	}
	return false
}

func setEqual(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	ma := map[string]bool{}
	for _, v := range a {
		ma[v] = true
	}
	for _, v := range b {
		if !ma[v] {
			return false
		}
	}
	return true
}

// setDiff 集合差异描述（多/少，供停止报告）。
func setDiff(got, want []string) string {
	if setEqual(got, want) {
		return ""
	}
	mg := map[string]bool{}
	for _, v := range got {
		mg[v] = true
	}
	mw := map[string]bool{}
	for _, v := range want {
		mw[v] = true
	}
	var extra, missing []string
	for _, v := range got {
		if !mw[v] {
			extra = append(extra, v)
		}
	}
	for _, v := range want {
		if !mg[v] {
			missing = append(missing, v)
		}
	}
	sort.Slice(extra, func(i, j int) bool { return uidLess(extra[i], extra[j]) })
	sort.Slice(missing, func(i, j int) bool { return uidLess(missing[i], missing[j]) })
	return fmt.Sprintf("多出 %v 缺少 %v", extra, missing)
}

// uidLess 业务 UID 按数值升序（同为纯数字字符串）。
func uidLess(a, b string) bool {
	ai, aerr := strconv.ParseUint(a, 10, 64)
	bi, berr := strconv.ParseUint(b, 10, 64)
	if aerr == nil && berr == nil {
		return ai < bi
	}
	return a < b
}

// ---- C1-10000：accounts-only 有界并发准备（round2 修正版） ----

const (
	accountsOnlyWorkers = 8  // 固定 worker 数（任务队列消费，不为每用户开 goroutine）
	accountsOnlyRPS     = 20 // 全局最多 20 次 HTTP 请求/秒（注册+登录共享同一限速）
)

// rateLimiter 全局令牌节奏（时间驱动，不引入依赖）。
type rateLimiter struct {
	mu   sync.Mutex
	next time.Time
}

func (l *rateLimiter) acquire(interval time.Duration) {
	l.mu.Lock()
	t := l.next
	now := time.Now()
	if t.Before(now) {
		t = now
	}
	l.next = t.Add(interval)
	l.mu.Unlock()
	if wait := time.Until(t); wait > 0 {
		time.Sleep(wait)
	}
}

// journal 追加一行进度（attempted/registered/conflicted）；Sync 成功才算持久化。
// 写失败必须停止（证据不可丢）；registered 只登记 UID 事实，不声称 UIDVerified
// （UIDVerified 只能来自本轮真实登录比对）。
func journalAppend(path string, user, mark, uid string) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return err
	}
	defer f.Close()
	line := fmt.Sprintf("{\"u\":%q,\"m\":%q", user, mark)
	if uid != "" {
		line += fmt.Sprintf(",\"uid\":%q", uid)
	}
	line += "}\n"
	if _, werr := f.WriteString(line); werr != nil {
		return werr
	}
	return f.Sync()
}

// journalReplay 续接回放：attempted/registered/conflicted 落到用户状态。
// 逐行解析：任何完整行损坏（含中间截断）都拒绝续接（证据存疑，人工处置）；
// 仅容忍末尾无换行符的残行（crash 撕裂写，续跑时按未决核实或重新登记恢复）。
func journalReplay(st *BatchState, path string) error {
	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return nil
		}
		return fmt.Errorf("journal 不可读: %w", err)
	}
	byUser := map[string]*UserState{}
	for i := range st.Users {
		byUser[st.Users[i].Username] = &st.Users[i]
	}
	lines := strings.Split(string(data), "\n")
	lineNo := 0
	for li, line := range lines {
		if line == "" {
			continue // 文件以换行结尾产生的空尾段
		}
		lineNo++
		var rec struct {
			U   string `json:"u"`
			M   string `json:"m"`
			UID string `json:"uid"`
		}
		if uerr := json.Unmarshal([]byte(line), &rec); uerr != nil {
			// 仅最后一段无换行符（写入未完成）容忍为截断；其余一律拒绝
			if li == len(lines)-1 {
				break
			}
			return fmt.Errorf("journal 第 %d 行损坏（拒绝续接，需人工处置）: %w", lineNo, uerr)
		}
		u := byUser[rec.U]
		if u == nil || rec.M == "" {
			continue
		}
		switch rec.M {
		case "attempted":
			u.Attempted = true
		case "registered":
			// 只登记事实：attempted+registered+UID；UIDVerified 留给本轮真实登录
			u.Attempted, u.Registered, u.UID = true, true, rec.UID
		case "conflicted":
			u.Attempted, u.Conflicted = true, true
		default:
			return fmt.Errorf("journal 第 %d 行未知标记 %q（拒绝续接）", lineNo, rec.M)
		}
	}
	return nil
}

// registerAllAccountsOnly：固定 8 worker 消费任务队列；全局 20 req/s 共享限速；
// attempted 在任何 POST 之前 journal 持久化（Sync）；注册每用户恰一次 POST；
// 每轮对每个注册账号真实登录核对一次（本轮已核对的不重复）。
func (r *Runner) registerAllAccountsOnly() error {
	journal := r.in.StateFile + ".journal"
	if err := journalReplay(r.state, journal); err != nil {
		return err // 证据损坏：零 HTTP 拒绝
	}
	interval := time.Second / accountsOnlyRPS
	limiter := &rateLimiter{next: time.Now()}
	var journalMu sync.Mutex // journal 追加互斥（多 worker 共享同一文件）
	appendJournal := func(user, mark, uid string) error {
		journalMu.Lock()
		defer journalMu.Unlock()
		return journalAppend(journal, user, mark, uid)
	}
	var failMu sync.Mutex
	var failErr error
	halt := func(err error) {
		failMu.Lock()
		if failErr == nil {
			failErr = err
		}
		failMu.Unlock()
	}
	failed := func() bool {
		failMu.Lock()
		defer failMu.Unlock()
		return failErr != nil
	}
	var stMu sync.Mutex // 短时状态锁：只保护字段写入与 tokens
	verifiedThisRun := map[int]bool{}

	// 单用户 HTTP+状态处理；返回是否要求停止后续任务。
	process := func(i int, fresh bool) {
		u := &r.state.Users[i]
		iu := r.inputUser(i)
		if fresh {
			// 写前登记 attempted（journal Sync 完成才允许 POST）→ 唯一一次注册 POST；
			// 在 worker 内逐用户登记（预登记全量会让"已登记但未 POST"的用户在续跑时
			// 变成无法核实的未决，破坏中断续跑）。登记失败 = 禁止本次 HTTP 写入。
			if jerr := appendJournal(iu.Username, "attempted", ""); jerr != nil {
				halt(&StopOutcome{Step: "journal:" + iu.Username,
					Reason: "attempted 落盘失败，已禁止后续 HTTP 写入: " + jerr.Error()})
				return
			}
			stMu.Lock()
			u.Attempted = true
			stMu.Unlock()
			limiter.acquire(interval)
			uid, err := r.client.Register(iu.Username, iu.Password, iu.Phone)
			switch {
			case err == nil:
				stMu.Lock()
				u.UID, u.Registered = uid, true
				stMu.Unlock()
				if jerr := appendJournal(iu.Username, "registered", uid); jerr != nil {
					halt(&StopOutcome{Step: "journal:" + iu.Username,
						Reason: "registered 落盘失败（证据不可丢）: " + jerr.Error()})
					return
				}
				r.logf("注册成功 %s", iu.Username)
			case IsBusiness(err) && strings.Contains(BusinessMsg(err), "已存在"):
				stMu.Lock()
				u.Conflicted = true
				stMu.Unlock()
				if jerr := appendJournal(iu.Username, "conflicted", ""); jerr != nil {
					halt(&StopOutcome{Step: "journal:" + iu.Username,
						Reason: "conflicted 落盘失败（证据不可丢）: " + jerr.Error()})
					return
				}
				halt(&StopOutcome{Step: "register:" + iu.Username,
					Reason: "唯一 POST 明确业务冲突（已存在）：同账号先于本批存在，需人工处置"})
				return
			case IsBusiness(err):
				halt(&StopOutcome{Step: "register:" + iu.Username, Reason: err.Error()})
				return
			case IsTransport(err):
				// 响应丢失：登录核实；不可核实即保持未决停止（不重复 POST）
				limiter.acquire(interval)
				token, jwtUID, lerr := r.loginHTTP(i)
				if lerr != nil || jwtUID == "" {
					halt(&StopOutcome{Step: "register:" + iu.Username,
						Reason: "注册响应丢失且登录无法核实（保持未决，停止而非重复注册）"})
					return
				}
				stMu.Lock()
				u.UID, u.Registered, u.UIDVerified = jwtUID, true, true
				r.tokens[i] = token
				verifiedThisRun[i] = true
				stMu.Unlock()
				if jerr := appendJournal(iu.Username, "registered", jwtUID); jerr != nil {
					halt(&StopOutcome{Step: "journal:" + iu.Username,
						Reason: "registered 落盘失败（证据不可丢）: " + jerr.Error()})
					return
				}
			default:
				halt(&StopOutcome{Step: "register:" + iu.Username, Reason: err.Error()})
				return
			}
		} else if u.Attempted && !u.Registered {
			// 上轮未决：只经真实登录核实（零注册调用）；采纳=本轮已核对
			limiter.acquire(interval)
			token, jwtUID, lerr := r.loginHTTP(i)
			if lerr != nil || jwtUID == "" {
				reason := "上轮注册结果未决且登录核实失败（不重复注册）"
				if lerr != nil && IsTransport(lerr) {
					reason = "上轮注册结果未决且登录核实因网络失败（保持未决，不重复注册）"
				}
				halt(&StopOutcome{Step: "register:" + iu.Username, Reason: reason})
				return
			}
			stMu.Lock()
			if u.UID != "" && u.UID != jwtUID {
				stMu.Unlock()
				halt(&StopOutcome{Step: "register:" + iu.Username,
					Reason: fmt.Sprintf("UID 不一致（记录 %s vs 登录 %s）", u.UID, jwtUID)})
				return
			}
			u.UID, u.Registered, u.UIDVerified = jwtUID, true, true
			r.tokens[i] = token
			verifiedThisRun[i] = true
			stMu.Unlock()
			if jerr := appendJournal(iu.Username, "registered", jwtUID); jerr != nil {
				halt(&StopOutcome{Step: "journal:" + iu.Username,
					Reason: "registered 落盘失败（证据不可丢）: " + jerr.Error()})
				return
			}
			r.logf("登录核实成功 %s（UID 续接）", iu.Username)
		}
		// verifiedThisRun 只能由 process 内真正做过登录核对的分支登记（各自已在
		// stMu 下完成）；fresh 唯一 POST 成功路径未做登录核对，留给末尾统一核对，
		// 不得在此虚标（虚标会让该账号本轮跳过真实登录核对）。
	}

	runQueue := func(indices []int, fresh bool) {
		if len(indices) == 0 {
			return
		}
		q := make(chan int, len(indices))
		for _, i := range indices {
			q <- i
		}
		close(q)
		var wg sync.WaitGroup
		for w := 0; w < accountsOnlyWorkers; w++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				for i := range q {
					if failed() {
						return
					}
					process(i, fresh)
				}
			}()
		}
		wg.Wait()
	}

	// 分类：冲突即停；未决先行恢复（零注册）；fresh 随后唯一 POST。
	// fresh 的 attempted 写前登记由 worker 在 POST 前逐用户完成（见 process）。
	var undetermined, fresh []int
	for i := range r.state.Users {
		u := r.state.Users[i]
		switch {
		case u.Conflicted:
			return &StopOutcome{Step: "register:" + u.Username,
				Reason: "先前唯一 POST 已明确业务冲突（已存在），需人工处置，不覆盖不复用"}
		case u.Registered:
			// 已注册：统一走最终登录核对（本轮一次）
		case u.Attempted:
			undetermined = append(undetermined, i)
		default:
			fresh = append(fresh, i)
		}
	}
	runQueue(undetermined, false)
	if !failed() {
		runQueue(fresh, true)
	}
	if failed() {
		_ = r.state.Save(r.in.StateFile)
		return failErr
	}
	// 最终核对：每个注册账号本轮恰一次真实登录核对（process 已核对的跳过）
	var pending []int
	for i := range r.state.Users {
		if !r.state.Users[i].Registered {
			continue
		}
		stMu.Lock()
		done := verifiedThisRun[i]
		stMu.Unlock()
		if !done {
			pending = append(pending, i)
		}
	}
	q := make(chan int, len(pending))
	for _, i := range pending {
		q <- i
	}
	close(q)
	var wg sync.WaitGroup
	var verifyErr error
	var vMu sync.Mutex
	for w := 0; w < accountsOnlyWorkers; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := range q {
				if verifyErr != nil {
					return
				}
				limiter.acquire(interval)
				token, jwtUID, err := r.loginHTTP(i)
				if err != nil {
					vMu.Lock()
					if verifyErr == nil {
						verifyErr = &StopOutcome{Step: "login:" + r.state.Users[i].Username,
							Reason: "登录失败: " + err.Error()}
					}
					vMu.Unlock()
					return
				}
				stMu.Lock()
				u := &r.state.Users[i]
				if u.UID != "" && u.UID != jwtUID {
					vMu.Lock()
					if verifyErr == nil {
						verifyErr = &StopOutcome{Step: "login:" + u.Username,
							Reason: fmt.Sprintf("UID 不一致（记录 %s vs 登录 %s）", u.UID, jwtUID)}
					}
					stMu.Unlock()
					vMu.Unlock()
					return
				}
				u.UID, u.UIDVerified = jwtUID, true
				r.tokens[i] = token
				stMu.Unlock()
			}
		}()
	}
	wg.Wait()
	if verifyErr != nil {
		_ = r.state.Save(r.in.StateFile)
		return verifyErr
	}
	// UID 唯一性硬校验（每台 connect 按 UID 替换旧连接 → 必须全员互异）
	seen := map[string]bool{}
	for i := range r.state.Users {
		uid := r.state.Users[i].UID
		if uid == "" || uid == "0" {
			return &StopOutcome{Step: "uid-check", Reason: fmt.Sprintf("%s UID 为空/零值", r.state.Users[i].Username)}
		}
		if seen[uid] {
			return &StopOutcome{Step: "uid-check", Reason: fmt.Sprintf("UID 重复: %s", uid)}
		}
		seen[uid] = true
	}
	return r.state.Save(r.in.StateFile)
}
