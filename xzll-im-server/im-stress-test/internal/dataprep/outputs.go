package dataprep

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
)

// 输出契约：账号 CSV（压测器 writeAccounts 同构：username,password 带表头）、
// 成员清单 JSON（与 internal/profile.go loadGroupMembers 同构：groupId 为 JSON 数字、
// members 为 JSON 数字数组——经 ParseInt/ParseUint 精确编码，不经 float64）、
// 非秘密准备摘要。已存在文件内容不一致 → 拒绝覆盖（明确续接，不默认覆盖）。

// MembersFile 成员清单文件结构（loadGroupMembers 契约：int64 groupId / []uint64 members）。
type MembersFile struct {
	GroupID int64    `json:"groupId"`
	Members []uint64 `json:"members"`
}

// Summary 非秘密准备摘要（不含密码/token/密钥；GeneratedAt=清单 CreatedAt 稳定值，
// 幂等续接重复运行时字节一致）。FriendPair/GroupID 仅缺省模式填写。
type Summary struct {
	BatchID     string   `json:"batchId"`
	Endpoint    string   `json:"endpoint"`
	Users       int      `json:"users"`
	UIDs        []string `json:"uids"`
	FriendPair  []string `json:"friendPair,omitempty"`
	GroupID     string   `json:"groupId,omitempty"`
	GeneratedAt string   `json:"generatedAt"`
}

// WriteOutputs 写全部输出；任一已存在文件内容不一致即拒绝。
// accounts-only 模式：仅账号 CSV + 摘要（不产生 members 文件）。
func WriteOutputs(in *Input, state *BatchState) error {
	// 账号 CSV（凭据文件，0600）
	csv := "username,password\n"
	for _, u := range in.Users {
		csv += u.Username + "," + u.Password + "\n"
	}
	if err := writeIfCompatible(in.AccountsOut, []byte(csv), 0o600); err != nil {
		return err
	}
	if in.Mode == ModeAccountsOnly {
		// 非秘密摘要（UID 按数值升序；无好友/群字段）
		uids := make([]string, 0, len(state.Users))
		for i := range state.Users {
			uids = append(uids, state.Users[i].UID)
		}
		sort.Slice(uids, func(i, j int) bool { return uidLess(uids[i], uids[j]) })
		sum, err := json.MarshalIndent(Summary{
			BatchID: state.BatchID, Endpoint: state.Endpoint,
			Users: len(state.Users), UIDs: uids,
			GeneratedAt: state.CreatedAt.Format("2006-01-02T15:04:05Z07:00"),
		}, "", "  ")
		if err != nil {
			return err
		}
		return writeIfCompatible(in.SummaryOut, append(sum, '\n'), 0o600)
	}
	// 成员清单：精确数值编码（groupId int64 / members uint64），解析失败即停止不伪造
	gid, err := strconv.ParseInt(state.Group.GroupID, 10, 64)
	if err != nil {
		return &StopOutcome{Step: "output-members", Reason: fmt.Sprintf("groupId %q 非数值: %v", state.Group.GroupID, err)}
	}
	members := make([]uint64, 0, len(state.Users))
	for i := range state.Users {
		v, perr := strconv.ParseUint(state.Users[i].UID, 10, 64)
		if perr != nil {
			return &StopOutcome{Step: "output-members", Reason: fmt.Sprintf("UID %q 非数值: %v", state.Users[i].UID, perr)}
		}
		members = append(members, v)
	}
	sort.Slice(members, func(i, j int) bool { return members[i] < members[j] })
	mj, err := json.MarshalIndent(MembersFile{GroupID: gid, Members: members}, "", "  ")
	if err != nil {
		return err
	}
	if err := writeIfCompatible(in.MembersOut, append(mj, '\n'), 0o600); err != nil {
		return err
	}
	// 非秘密摘要（GeneratedAt 取清单稳定 CreatedAt → 幂等）
	uidStrs := make([]string, 0, len(members))
	for _, v := range members {
		uidStrs = append(uidStrs, strconv.FormatUint(v, 10))
	}
	sum, err := json.MarshalIndent(Summary{
		BatchID: state.BatchID, Endpoint: state.Endpoint,
		Users: len(state.Users), UIDs: uidStrs,
		FriendPair:  []string{state.FriendPair.UserA, state.FriendPair.UserB},
		GroupID:     state.Group.GroupID,
		GeneratedAt: state.CreatedAt.Format("2006-01-02T15:04:05Z07:00"),
	}, "", "  ")
	if err != nil {
		return err
	}
	return writeIfCompatible(in.SummaryOut, append(sum, '\n'), 0o600)
}

// writeIfCompatible 幂等写出：已存在则必须是 0600 普通文件（权限被放宽即明确拒绝，
// 不覆盖不删除），内容一致 → 跳过，不一致 → 拒绝覆盖；不存在 → 创建
// （目录 0700、文件指定权限；临时文件先删后写并显式 0600）。
func writeIfCompatible(path string, data []byte, perm os.FileMode) error {
	if st, statErr := os.Stat(path); statErr == nil {
		if !st.Mode().IsRegular() {
			return &PolicyError{Reason: fmt.Sprintf("输出文件已存在且不是普通文件，拒绝处理（需人工处置）: %s", path)}
		}
		if st.Mode().Perm() != 0o600 {
			return &PolicyError{Reason: fmt.Sprintf("输出文件已存在但权限为 %o（契约要求 0600），拒绝处理（需人工收紧权限，不自动改动）: %s", st.Mode().Perm(), path)}
		}
	}
	if existing, err := os.ReadFile(path); err == nil {
		if string(existing) != string(data) {
			return &PolicyError{Reason: fmt.Sprintf("输出文件已存在且内容不一致，拒绝覆盖（需人工处置）: %s", path)}
		}
		return nil
	} else if !os.IsNotExist(err) {
		return fmt.Errorf("输出文件读取失败: %w", err)
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	tmp := path + ".tmp"
	_ = os.Remove(tmp) // 不沿用既有临时文件的宽权限
	if err := os.WriteFile(tmp, data, perm); err != nil {
		return err
	}
	if err := os.Chmod(tmp, perm); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
