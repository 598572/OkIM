// prepare-data 压测数据准备工具（pressure-test-data-api-v1）。
//
// 用法：
//
//	prepare-data -input /path/prepare.json             # 完整准备（注册→登录→好友→建群→核验→输出）
//	prepare-data -input /path/prepare.json -preflight  # 仅本地校验（零网络）
//
// 输入为仓库外 0600 JSON（users ≤10、端点白名单 101/131/132/200、密钥环境变量名引用）。
// 退出码：0=完成；1=配置/输入错误；2=保护策略拒绝（白名单/权限/密钥）；3=停止（无法唯一核实/明确失败）。
// 凭据卫生：账号密码/token/密钥不进入日志与错误正文。
package main

import (
	"flag"
	"fmt"
	"log"
	"os"

	"im-stress-test/internal/dataprep"
)

func main() {
	os.Exit(run(os.Args[1:]))
}

func run(args []string) int {
	fs := flag.NewFlagSet("prepare-data", flag.ContinueOnError)
	inputPath := fs.String("input", "", "准备输入 JSON（仓库外 0600）")
	preflight := fs.Bool("preflight", false, "仅本地校验（绝不 HTTP/登录/造数）")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *inputPath == "" {
		fmt.Println("缺少 -input（准备输入 JSON，仓库外 0600）")
		return 1
	}

	in, err := dataprep.LoadInput(*inputPath)
	if err != nil {
		var pe *dataprep.PolicyError
		if asPolicy(err, &pe) {
			fmt.Printf("拒绝运行: %v\n", err)
			return 2
		}
		fmt.Printf("输入校验失败: %v\n", err)
		return 1
	}

	// 预检：本地校验端点白名单（网关+注册源）与密钥环境变量存在性，零网络
	if err := dataprep.ValidateEndpoint(in.Endpoint, dataprep.ProductionHosts); err != nil {
		fmt.Printf("拒绝运行: %v\n", err)
		return 2
	}
	if err := dataprep.ValidateEndpoint(in.RegisterEndpoint, dataprep.ProductionHosts); err != nil {
		fmt.Printf("拒绝运行: 注册源不合法: %v\n", err)
		return 2
	}
	if os.Getenv(in.RegisterKeyEnv) == "" {
		fmt.Printf("拒绝运行: 环境变量 %s 未设置（注册专用密钥）\n", in.RegisterKeyEnv)
		return 2
	}
	if *preflight {
		fmt.Println("=== prepare-data 预检（零网络） ===")
		mode := in.Mode
		if mode == "" {
			mode = "default(10人好友/群)"
		}
		fmt.Printf("batchId=%s mode=%s endpoint=%s users=%d groupName=%s\n",
			in.BatchID, mode, in.Endpoint, len(in.Users), in.GroupName)
		fmt.Println("本地校验通过：格式/数量/命名空间/白名单/权限；未发出任何网络请求")
		return 0
	}

	state, err := dataprep.Run(in, dataprep.ProductionHosts, func(format string, a ...any) {
		log.Printf(format, a...) // 仅用户名/UID/groupId 等非秘密字段
	})
	if err != nil {
		var pe *dataprep.PolicyError
		if asPolicy(err, &pe) {
			fmt.Printf("拒绝运行: %v\n", err)
			return 2
		}
		var so *dataprep.StopOutcome
		if asStop(err, &so) {
			fmt.Printf("准备停止（清单已落盘，可修复后续接）: %v\n", err)
			return 3
		}
		fmt.Printf("准备失败: %v\n", err)
		return 3
	}
	if state != nil && state.Mode == dataprep.ModeAccountsOnly {
		fmt.Printf("完成：仅账号准备 users=%d 输出 accounts=%s summary=%s（无好友/群/members）\n",
			len(state.Users), in.AccountsOut, in.SummaryOut)
	} else if state != nil && state.Group.Verified {
		fmt.Printf("完成：groupId=%s 输出 accounts=%s members=%s summary=%s\n",
			state.Group.GroupID, in.AccountsOut, in.MembersOut, in.SummaryOut)
	}
	return 0
}

func asPolicy(err error, target **dataprep.PolicyError) bool {
	pe, ok := err.(*dataprep.PolicyError)
	if ok {
		*target = pe
	}
	return ok
}

func asStop(err error, target **dataprep.StopOutcome) bool {
	so, ok := err.(*dataprep.StopOutcome)
	if ok {
		*target = so
	}
	return ok
}
