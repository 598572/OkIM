package internal

import (
	"fmt"
	"log"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// Pool 管理多个 WSClient 连接（真实登录契约版：每连接一个独立账号）
type Pool struct {
	clients []*WSClient
	config  *Config
	targets []string
	mu      sync.Mutex
}

// NewPool 创建连接池
func NewPool(config *Config) *Pool {
	return &Pool{
		clients: make([]*WSClient, 0, config.Connections),
		config:  config,
		targets: config.Targets,
	}
}

// ConnectAll 登录 + 建连所有连接：
// - 每个连接使用账号文件中的一个独立账号（真实登录拿 token，uid 来自 JWT）；
// - 登录失败按原因计数；开头连续失败达阈值即中止（凭据/入口问题 fail-fast，不打爆 im-auth）；
// - 建连节奏按 RampUp（每秒新增连接数）。
func (p *Pool) ConnectAll() error {
	rampUp := p.config.RampUp
	if rampUp <= 0 {
		rampUp = 100
	}
	interval := time.Second / time.Duration(rampUp)

	accounts, err := LoadAccounts(p.config.AccountsCSV, p.config.Connections)
	if err != nil {
		return err
	}
	login := NewDefaultLoginClient(p.config.AuthBase, p.config.DeviceType)

	var successCount atomic.Int64
	var loginFailCount atomic.Int64
	var dialFailCount atomic.Int64

	for i := 0; i < p.config.Connections; i++ {
		target := p.targets[i%len(p.targets)] // 轮询分配
		acct := accounts[i]

		lr, err := login.Login(acct.Username, acct.Password)
		if err != nil {
			loginFailCount.Add(1)
			LoginFail.WithLabelValues(loginFailReason(err)).Inc()
			log.Printf("登录失败 %s: %v", acct, err) // acct 只含序号，不含凭据
			// 开头即连续失败：账号/入口有问题，中止避免无意义重试
			if successCount.Load() == 0 && loginFailCount.Load() >= 5 {
				return fmt.Errorf("前 %d 个账号全部登录失败，中止（检查账号文件与登录入口）", loginFailCount.Load())
			}
			continue
		}
		LoginOk.Inc()

		client, err := NewWSClient(target, lr.UID, lr.Token, nil)
		if err != nil {
			dialFailCount.Add(1)
			log.Printf("建连失败 %s -> %s: %v", acct, target, err)
			continue
		}

		client.StartHeartbeat(p.config.Heartbeat)
		p.mu.Lock()
		p.clients = append(p.clients, client)
		p.mu.Unlock()
		successCount.Add(1)

		if (i+1)%20 == 0 || i+1 == p.config.Connections {
			log.Printf("进度: %d/%d (登录成功: %d, 登录失败: %d, 建连失败: %d)",
				i+1, p.config.Connections, successCount.Load(), loginFailCount.Load(), dialFailCount.Load())
		}

		time.Sleep(interval)
	}

	log.Printf("登录+建连完成: 成功=%d, 登录失败=%d, 建连失败=%d",
		successCount.Load(), loginFailCount.Load(), dialFailCount.Load())
	return nil
}

// loginFailReason 把登录错误归类到稳定的 label（避免高基数）
func loginFailReason(err error) string {
	switch {
	case strings.Contains(err.Error(), "网络"):
		return "network"
	case strings.Contains(err.Error(), "非 200"):
		return "http_status"
	case strings.Contains(err.Error(), "登录被拒绝"):
		return "rejected"
	case strings.Contains(err.Error(), "JWT"):
		return "jwt_parse"
	default:
		return "other"
	}
}

// ClientCount 返回当前连接数
func (p *Pool) ClientCount() int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return len(p.clients)
}

// Client 返回指定索引的客户端
func (p *Pool) Client(idx int) *WSClient {
	p.mu.Lock()
	defer p.mu.Unlock()
	if idx < 0 || idx >= len(p.clients) {
		return nil
	}
	return p.clients[idx]
}

// CloseAll 关闭所有连接
func (p *Pool) CloseAll() {
	p.mu.Lock()
	defer p.mu.Unlock()
	for _, c := range p.clients {
		c.Close()
	}
	p.clients = nil
	log.Println("所有连接已关闭")
}
