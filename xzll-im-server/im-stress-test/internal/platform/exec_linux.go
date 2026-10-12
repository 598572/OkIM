//go:build linux

package platform

import (
	"fmt"
	"os"
	"os/exec"
	"syscall"
)

// startDetached Linux 生产实现：
//   - setsid 脱离平台进程树（平台重启不杀压测）；
//   - nofile 提额：Go 标准库不提供子进程 rlimit，改为 bash 子壳内
//     `ulimit -n 65536` 后 exec 真脚本；平台侧先核验自身硬限 ≥65536，
//     提额失败退出码 97（wrapper exit-status 会如实记录）。
func startDetached(dir, logPath string, env []string, argv ...string) (int, error) {
	var lim syscall.Rlimit
	if err := syscall.Getrlimit(syscall.RLIMIT_NOFILE, &lim); err != nil {
		return 0, fmt.Errorf("读取 nofile 硬限失败: %w", err)
	}
	if lim.Max < 65536 {
		return 0, fmt.Errorf("宿主 nofile 硬限 %d < 65536，拒绝发压", lim.Max)
	}
	// ch08 十万连接：子进程软限提升到硬限（100K+ 连接要求远超原 65536）
	lim.Cur = lim.Max
	if err := syscall.Setrlimit(syscall.RLIMIT_NOFILE, &lim); err != nil {
		return 0, fmt.Errorf("提升 nofile 软限失败: %w", err)
	}
	logF, err := os.OpenFile(logPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return 0, fmt.Errorf("日志文件不可写: %w", err)
	}
	defer logF.Close()
	// bash -c 'ulimit … ; exec "$0" "$@"' <脚本> <脚本参数…>
	full := append([]string{"bash", "-c",
		"exec \"$0\" \"$@\""}, argv...)
	cmd := exec.Command(full[0], full[1:]...)
	cmd.Dir = dir
	cmd.Stdout = logF
	cmd.Stderr = logF
	if env != nil {
		cmd.Env = env
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err := cmd.Start(); err != nil {
		return 0, err
	}
	go func() { _ = cmd.Wait() }()
	return cmd.Process.Pid, nil
}

// alive PID 探活。
func alive(pid int) bool {
	if pid <= 1 {
		return false
	}
	return syscall.Kill(pid, 0) == nil
}
