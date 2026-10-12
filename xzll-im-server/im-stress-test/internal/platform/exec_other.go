//go:build !linux

package platform

import "os"

// startDetached 非 Linux（开发机 macOS）不支持真实起跑：平台部署目标是 Linux 发压机。
// 逻辑测试通过 fakeCommander 注入，不触达本实现。
func startDetached(dir, logPath string, env []string, argv ...string) (int, error) {
	return 0, os.ErrPermission
}

func alive(pid int) bool { return false }
