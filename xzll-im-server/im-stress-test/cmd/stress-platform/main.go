// stress-platform 压测平台后端：编排 200 发压机本机的压测脚本、产物与监控查询。
// 部署形态：单二进制 + systemd（-root 指向压测工具根目录）。
package main

import (
	"embed"
	"flag"
	"io/fs"
	"log"
	"net/http"

	"im-stress-test/internal/platform"
)

//go:embed all:static
var staticFS embed.FS

func main() {
	root := flag.String("root", "/home/xzll/ch08-c1-10000", "压测工具根目录（scripts/ profiles/ runs/ bin/）")
	addr := flag.String("addr", ":8095", "监听地址")
	prom := flag.String("prom", "http://127.0.0.1:19090", "Prometheus 基地址（反代目标）")
	envFile := flag.String("dataprep-env", "/home/xzll/ch08-k0/data/pressure-test.env", "造数密钥 env 文件（空=禁用造数）")
	flag.Parse()

	cfg := &platform.Config{
		Root:            *root,
		Addr:            *addr,
		PromURL:         *prom,
		DataprepEnvFile: *envFile,
		BatchRoots: []string{
			"/home/xzll/ch08-k0",
			"/home/xzll/ch08-c1-100",
			"/home/xzll/ch08-c1-10000",
		},
		MinNofile: 65536,
	}
	if err := cfg.Validate(); err != nil {
		log.Fatalf("平台配置校验失败: %v", err)
	}
	static, err := fs.Sub(staticFS, "static")
	if err != nil {
		log.Fatalf("内嵌静态资源不可用: %v", err)
	}
	ex := platform.NewExecutor(cfg)
	srv := platform.NewServer(cfg, ex, static)
	log.Printf("stress-platform 启动: addr=%s root=%s prom=%s", *addr, *root, *prom)
	log.Fatal(http.ListenAndServe(*addr, srv))
}
