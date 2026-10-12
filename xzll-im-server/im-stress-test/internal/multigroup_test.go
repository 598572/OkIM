package internal

import (
	"os"
	"path/filepath"
	"testing"
)

// T3：多群成员文件装载（数组格式），单群对象向后兼容。
func TestLoadGroupMembersFileMulti(t *testing.T) {
	dir := t.TempDir()
	arrayJSON := `[
		{"groupId": 100, "members": [7, 3, 5]},
		{"groupId": 200, "members": [9, 1]}
	]`
	path := filepath.Join(dir, "multi.json")
	if err := os.WriteFile(path, []byte(arrayJSON), 0o600); err != nil {
		t.Fatal(err)
	}
	specs, err := loadGroupMembersFile(path, 0)
	if err != nil {
		t.Fatalf("多群装载失败: %v", err)
	}
	if len(specs) != 2 {
		t.Fatalf("应解析出 2 群，得到 %d", len(specs))
	}
	if specs[0].GroupID != 100 || len(specs[0].Members) != 3 {
		t.Fatalf("群 100 不符: %v", specs[0].Members)
	}
	if specs[1].GroupID != 200 || len(specs[1].Members) != 2 {
		t.Fatalf("群 200 不符: %+v", specs[1])
	}

	singleJSON := `{"groupId": 300, "members": [2, 1]}`
	path2 := filepath.Join(dir, "single.json")
	if err := os.WriteFile(path2, []byte(singleJSON), 0o600); err != nil {
		t.Fatal(err)
	}
	specs2, err := loadGroupMembersFile(path2, 300)
	if err != nil {
		t.Fatalf("单群装载失败: %v", err)
	}
	if len(specs2) != 1 || specs2[0].GroupID != 300 || len(specs2[0].Members) != 2 {
		t.Fatalf("单群向后兼容不符: %+v", specs2)
	}
}

// T3：expectedRecipients 按发送者所在群取预期集（多群不串）。
func TestExpectedRecipientsMultiGroup(t *testing.T) {
	model := DeliveryModel{
		Kind:            "group",
		SenderUIDs:      []uint64{7, 9},
		GroupMembers:    []uint64{1, 3, 5, 7, 1 + 100, 9},
		GroupRecipients: [][]uint64{{1, 3, 5, 7}, {1 + 100, 9}},
	}
	got := model.expectedRecipients("run:0:1") // senderIdx=0 → 群 A
	if len(got) != 4 || got[3] != 7 {
		t.Fatalf("sender0 预期集不符: %v", got)
	}
	got2 := model.expectedRecipients("run:1:1") // senderIdx=1 → 群 B
	if len(got2) != 2 || got2[0] != 101 {
		t.Fatalf("sender1 预期集不符（不得混入群 A 成员）: %v", got2)
	}
	// 单群回退（GroupRecipients=nil）
	legacy := DeliveryModel{Kind: "group", GroupMembers: []uint64{1, 2, 3}}
	if got3 := legacy.expectedRecipients("run:0:1"); len(got3) != 3 {
		t.Fatalf("单群回退不符: %v", got3)
	}
}

// T3：groupRecipientsOf 按发送者 uid 解析所在群成员。
func TestGroupRecipientsOf(t *testing.T) {
	specs := []GroupSpec{
		{GroupID: 100, Members: []uint64{1, 2, 3}},
		{GroupID: 200, Members: []uint64{8, 9}},
	}
	got := groupRecipientsOf(specs, []uint64{2, 9, 999})
	if len(got[0]) != 3 || len(got[1]) != 2 {
		t.Fatalf("解析不符: %v", got)
	}
	if got[2] != nil {
		t.Fatalf("未知 uid 应为 nil: %v", got[2])
	}
}
