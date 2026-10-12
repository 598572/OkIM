package dataprep

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"time"
)

// 批次状态清单（仓库外 0600）：只存用户名/UID/步骤状态等非秘密事实；
// 凭据不落状态文件（续接凭输入文件重新登录核实）。

// UserState 单用户进度。
type UserState struct {
	Username   string `json:"username"`
	UID        string `json:"uid,omitempty"`
	Registered bool   `json:"registered"`
	// Attempted 注册请求已发出前持久化的标记（响应丢失/进程中断时证明"本批已发起创建"，
	// 是登录核实恢复的唯一来源；没有该标记的"已存在"账号一律视为未知旧账号）
	Attempted bool `json:"attempted"`
	// UIDVerified 仅作进度记录；每轮运行仍须真实登录复核（不豁免）
	UIDVerified bool `json:"uidVerified"`
	// Conflicted 唯一 POST 明确业务冲突（已存在）已持久化——续接按冲突停止，
	// 不得再当"未决"经登录采纳（B 批第 0 项）
	Conflicted bool `json:"conflicted"`
}

// FriendPairState 首两人好友关系进度。
type FriendPairState struct {
	UserA     string `json:"userA"`
	UserB     string `json:"userB"`
	Attempted bool   `json:"attempted"` // 发送申请前持久化（响应丢失可经申请列表恢复）
	Done      bool   `json:"done"`      // 仅进度记录；每轮仍经好友列表接口复核
}

// GroupState 建群进度。
type GroupState struct {
	Name      string `json:"name"`
	GroupID   string `json:"groupId,omitempty"`
	Attempted bool   `json:"attempted"` // 创建请求发出前持久化（防服务器已建群后进程退出导致重复建群）
	Verified  bool   `json:"verified"`  // 仅进度记录；每轮仍经成员集合接口复核
}

// BatchState 批次清单（含输入绑定：模式/指纹/端点/用户名及顺序/群名，任一变化拒绝续接）。
type BatchState struct {
	// Mode 准备模式（缺省缺省字段=原 10 人好友/群模式；accounts-only=仅账号准备）。
	Mode             string          `json:"mode,omitempty"`
	BatchID          string          `json:"batchId"`
	Endpoint         string          `json:"endpoint"`
	RegisterEndpoint string          `json:"registerEndpoint"`
	InputFingerprint string          `json:"inputFingerprint"`
	Usernames        []string        `json:"usernames"`
	GroupName        string          `json:"groupName"`
	CreatedAt        time.Time       `json:"createdAt"` // 首次创建时刻（输出摘要的稳定时间源）
	Users            []UserState     `json:"users"`
	FriendPair       FriendPairState `json:"friendPair"`
	Group            GroupState      `json:"group"`
	UpdatedAt        time.Time       `json:"updatedAt"`
}

// LoadState 读取批次清单；文件不存在返回全新状态（首跑，CreatedAt=now 只设一次）。
// 已存在则绑定校验：batchId/endpoint/注册源/指纹（用户名及顺序人数+群名），
// 任一不符或清单用户数与输入不一致 → 拒绝（零 HTTP）。
func LoadState(path string, in *Input) (*BatchState, error) {
	data, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		fingerprint := in.Fingerprint()
		users := make([]UserState, len(in.Users))
		usernames := make([]string, len(in.Users))
		for i, u := range in.Users {
			users[i] = UserState{Username: u.Username}
			usernames[i] = u.Username
		}
		pairB := usernames[0]
		if len(usernames) > 1 {
			pairB = usernames[1]
		}
		pair, group := FriendPairState{UserA: usernames[0], UserB: pairB}, GroupState{Name: in.GroupName}
		if in.Mode == ModeAccountsOnly {
			// 仅账号模式：无好友/群语义，状态留零值
			pair, group = FriendPairState{}, GroupState{}
		}
		return &BatchState{
			Mode: in.Mode,
			BatchID: in.BatchID, Endpoint: in.Endpoint, RegisterEndpoint: in.RegisterEndpoint,
			InputFingerprint: fingerprint, Usernames: usernames, GroupName: in.GroupName,
			CreatedAt:  time.Now(),
			Users:      users,
			FriendPair: pair,
			Group:      group,
		}, nil
	}
	if err != nil {
		return nil, fmt.Errorf("批次清单读取失败: %w", err)
	}
	// 已有清单必须是 0600 普通文件（权限被放宽即拒绝）
	if s, statErr := os.Stat(path); statErr != nil || !s.Mode().IsRegular() || s.Mode().Perm() != 0o600 {
		if statErr != nil {
			return nil, fmt.Errorf("批次清单不可读: %w", statErr)
		}
		return nil, &PolicyError{Reason: fmt.Sprintf("批次清单权限必须 0600 普通文件，实际 %o: %s", s.Mode().Perm(), path)}
	}
	var st BatchState
	if err := json.Unmarshal(data, &st); err != nil {
		return nil, fmt.Errorf("批次清单解析失败（拒绝续接损坏清单）: %w", err)
	}
	if err := st.bindCheck(in); err != nil {
		return nil, err
	}
	return &st, nil
}

// bindCheck 清单与当前输入的绑定校验（任一不符拒绝，零 HTTP）。
func (s *BatchState) bindCheck(in *Input) error {
	refuse := func(reason string) error {
		return &PolicyError{Reason: "批次清单与当前输入不符，拒绝续接（零请求）: " + reason}
	}
	if s.BatchID != in.BatchID {
		return refuse(fmt.Sprintf("batchId 记录=%s 请求=%s", s.BatchID, in.BatchID))
	}
	// 模式切换（缺省↔accounts-only）零 HTTP 拒绝（C1-100-A）
	if s.Mode != in.Mode {
		return refuse(fmt.Sprintf("mode 记录=%q 请求=%q（模式切换不允许续接，请新建批次）", s.Mode, in.Mode))
	}
	if s.Endpoint != in.Endpoint {
		return refuse(fmt.Sprintf("endpoint 记录=%s 请求=%s", s.Endpoint, in.Endpoint))
	}
	if s.RegisterEndpoint != in.RegisterEndpoint {
		return refuse(fmt.Sprintf("registerEndpoint 记录=%s 请求=%s", s.RegisterEndpoint, in.RegisterEndpoint))
	}
	if s.GroupName != in.GroupName {
		return refuse(fmt.Sprintf("groupName 记录=%s 请求=%s", s.GroupName, in.GroupName))
	}
	if s.InputFingerprint != in.Fingerprint() {
		return refuse("输入指纹不符（用户名/顺序/人数/端点/群名发生变化）")
	}
	if len(s.Users) != len(in.Users) {
		return refuse(fmt.Sprintf("清单用户数 %d ≠ 输入用户数 %d", len(s.Users), len(in.Users)))
	}
	for i := range s.Users {
		if s.Users[i].Username != in.Users[i].Username {
			return refuse(fmt.Sprintf("users[%d] 顺序/用户名不符（清单=%s 输入=%s）", i, s.Users[i].Username, in.Users[i].Username))
		}
	}
	return nil
}

// Save 原子落盘（tmp+rename），权限 0600；已有临时文件不沿用宽权限（先删再写）。
func (s *BatchState) Save(path string) error {
	s.UpdatedAt = time.Now()
	data, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	tmp := path + ".tmp"
	_ = os.Remove(tmp) // 不沿用既有临时文件的宽权限
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	if err := os.Chmod(tmp, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
