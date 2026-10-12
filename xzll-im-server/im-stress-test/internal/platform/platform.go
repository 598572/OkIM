// Package platform 实现压测平台后端：编排 200 发压机本机的压测脚本与产物。
//
// 职责边界（一期）：
//   - 执行层：run-pressure.sh / stop-pressure.sh / prepare-data 的受控起停
//     （setsid 脱离平台进程树 + 子进程 nofile 提额到 65536，不达标拒绝发压）；
//   - 文件层：profiles / runs / 批次清单的只读汇总；
//   - 反代层：Prometheus 查询统一入口。
//
// 平台不重写压测器、不直接写任何压测产物内容；产物仍由压测器本体独占创建。
package platform

import (
	"fmt"
	"os"
	"path/filepath"
)

// Config 平台运行配置。
type Config struct {
	// Root 压测工具根目录（含 scripts/ profiles/ runs/ bin/）。
	Root string
	// Addr 监听地址（如 :8095）。
	Addr string
	// PromURL Prometheus 基地址（反代目标）。
	PromURL string
	// DataprepEnvFile prepare-data 注册密钥 env 文件（KEY=VALUE 行；只读入进程环境，不落日志）。
	DataprepEnvFile string
	// BatchRoots 批次账号根目录列表（每目录含 data/summary.json）。
	BatchRoots []string
	// BatchBase 新批次目录的允许基路径（默认 /home/xzll；测试注入临时目录）。
	BatchBase string
	// MinNofile 起跑压测前要求子进程达到的软上限。
	MinNofile uint64
}

// 路径助手（全部走 Root 拼接，杜绝绝对路径穿越）。
func (c *Config) scriptsDir() string  { return filepath.Join(c.Root, "scripts") }
func (c *Config) profilesDir() string { return filepath.Join(c.Root, "profiles") }
func (c *Config) runsDir() string     { return filepath.Join(c.Root, "runs") }
func (c *Config) logsDir() string     { return filepath.Join(c.Root, "logs") }
func (c *Config) binDir() string      { return filepath.Join(c.Root, "bin") }

func (c *Config) runPressureScript() string { return filepath.Join(c.scriptsDir(), "run-pressure.sh") }
func (c *Config) stopPressureScript() string {
	return filepath.Join(c.scriptsDir(), "stop-pressure.sh")
}
func (c *Config) prepareDataBin() string { return filepath.Join(c.binDir(), "prepare-data") }

// Validate 启动前检查关键路径存在，缺失即拒绝服务（fail-fast）。
func (c *Config) Validate() error {
	if c.BatchBase == "" {
		c.BatchBase = "/home/xzll"
	}
	for _, p := range []string{c.runPressureScript(), c.stopPressureScript(), c.profilesDir(), c.runsDir()} {
		if _, err := os.Stat(p); err != nil {
			return fmt.Errorf("平台根目录不完整，缺 %s: %w", p, err)
		}
	}
	return nil
}

// ensureDirs 建日志目录（权限 0700，产物不入库）。
func (c *Config) ensureLogsDir() error {
	return os.MkdirAll(c.logsDir(), 0o700)
}
