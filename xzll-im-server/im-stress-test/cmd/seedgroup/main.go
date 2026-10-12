// seedgroup：CH12 教学语料造数客户端（群消息，真实 protobuf-WS 链路）。
//
// 背景：CH12-APP round-1 与 CH12-ENHANCE round-2 的群001 语料由 /tmp 一次性脚本
// 生成（gen_group_msgs.py / send_at_bot.py），机器重启后丢失。本工具把该能力固化
// 进仓库：多账号真实登录 → WebSocket → GroupSendReq（可携带 at_user_ids 触发群助手），
// 逐条等待 type=7 受理响应，保证"发送即落库可对账"。
//
// 与压测场景（internal.GroupScenario）的分工：压测追求高吞吐（outbox/退役/单写者
// 状态机）；造数只求小批量、顺序、每条可确认，故不复用 WSClient，独立最小读写循环，
// 不触碰 CH8 热路径代码。
//
// 用法（账号文件必须在仓库外，格式 username,password，参考 docs/product-polish/test-accounts.md）：
//
//	go run ./cmd/seedgroup \
//	  -accounts-csv=/tmp/im-accounts.csv \
//	  -script=../../../../tools/group-seed/script-group001.json \
//	  -group-id=2086653373098102785 \
//	  -auth-base=http://192.168.1.131:8081 \
//	  -ws=192.168.1.131:10001
//
// 已知坑（CH12-D round-1 / ENHANCE round-2 实锤，发送前自查）：
//  1. 同账号二次登录踢线：手机在线的账号被脚本登录后会掉线，造数后需手机重登。
//  2. 群成员资格 fail-closed：im_group_member.status=2（曾退群）的账号消息被拒收；
//     Redis user:groups:<uid> 缺条目同样静默拒收——被拒收时先核对成员资格。
//  3. 消息索引依赖 RocketMQ XZLL-ASSISTANT-TOPIC，topic 丢失则落库成功但不进向量。
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"time"

	"im-stress-test/internal"
	pb "im-stress-test/internal/proto"

	"github.com/gorilla/websocket"
	"google.golang.org/protobuf/proto"
)

// ScriptLine 剧本一行：from 按账号文件的用户名；atBot=true 时结构化 @ 群助手（uid 由 -at-uid 指定）。
type ScriptLine struct {
	From  string `json:"from"`
	Text  string `json:"text"`
	AtBot bool   `json:"atBot,omitempty"`
}

type seedConn struct {
	account internal.Account
	uid     int64
	conn    *websocket.Conn
	resp    chan *pb.ImProtoResponse
}

func main() {
	accountsCSV := flag.String("accounts-csv", "", "账号文件（仓库外，每行 username,password，权限 600）")
	scriptPath := flag.String("script", "", "剧本 JSON（数组：[{from,text,atBot}]）")
	groupID := flag.Int64("group-id", 0, "目标群 ID")
	authBase := flag.String("auth-base", "http://192.168.1.131:8081", "登录基址（网关或 nginx）")
	wsTarget := flag.String("ws", "192.168.1.131:10001", "WebSocket 目标（im-connect）")
	atUID := flag.Int64("at-uid", 190000000001, "群助手机器人 uid（atBot=true 时写入 at_user_ids）")
	deviceType := flag.String("device-type", "1", "登录 device_type（1=android）")
	delayMs := flag.Int("delay-ms", 400, "两条消息间隔毫秒")
	ackTimeout := flag.Int("ack-timeout-ms", 5000, "单条 type=7 响应等待毫秒")
	flag.Parse()

	if *accountsCSV == "" || *scriptPath == "" || *groupID == 0 {
		fmt.Fprintln(os.Stderr, "缺少必填参数：-accounts-csv / -script / -group-id")
		flag.Usage()
		os.Exit(2)
	}

	script, err := loadScript(*scriptPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "剧本加载失败: %v\n", err)
		os.Exit(2)
	}
	accounts, err := internal.LoadAccounts(*accountsCSV, 1)
	if err != nil {
		fmt.Fprintf(os.Stderr, "账号加载失败: %v\n", err)
		os.Exit(2)
	}
	byName := make(map[string]internal.Account, len(accounts))
	for _, a := range accounts {
		byName[a.Username] = a
	}
	used := map[string]bool{}
	for i, line := range script {
		used[line.From] = true
		if _, ok := byName[line.From]; !ok {
			fmt.Fprintf(os.Stderr, "剧本第 %d 行的账号 %q 不在账号文件中\n", i+1, maskName(line.From))
			os.Exit(2)
		}
	}

	// 逐账号登录 + 建连（同账号二次登录会踢掉旧会话——含手机在线会话，见文件头坑 1）
	conns := make(map[string]*seedConn)
	for name := range used {
		acc := byName[name]
		login, err := internal.NewDefaultLoginClient(*authBase, *deviceType).Login(acc.Username, acc.Password)
		if err != nil {
			fmt.Fprintf(os.Stderr, "登录失败 %s: %v\n", maskName(name), err)
			os.Exit(1)
		}
		sc, err := dialSeed(*wsTarget, login.Token, login.UID)
		if err != nil {
			fmt.Fprintf(os.Stderr, "建连失败 %s(uid=%d): %v\n", maskName(name), login.UID, err)
			os.Exit(1)
		}
		sc.account = acc
		conns[name] = sc
		fmt.Printf("已连接 acct uid=%d（%s）\n", login.UID, maskName(name))
	}
	defer func() {
		for _, sc := range conns {
			_ = sc.conn.Close()
		}
	}()

	okN, failN := 0, 0
	for i, line := range script {
		sc := conns[line.From]
		frame, err := internal.BuildGroupFrameAt(sc.uid, *groupID, line.Text, atList(line.AtBot, uint64(*atUID)))
		if err != nil {
			fmt.Fprintf(os.Stderr, "第 %d 行组帧失败: %v\n", i+1, err)
			failN++
			continue
		}
		if err := sc.send(frame); err != nil {
			fmt.Fprintf(os.Stderr, "第 %d 行写出失败: %v\n", i+1, err)
			failN++
			continue
		}
		resp, err := sc.waitResponse(*ackTimeout)
		if err != nil {
			fmt.Fprintf(os.Stderr, "第 %d 行（%s）无 type=7 响应: %v\n", i+1, maskName(line.From), err)
			failN++
			continue
		}
		switch resp.GetCode() {
		case 1:
			okN++
		case -1, -5:
			fmt.Fprintf(os.Stderr, "第 %d 行（%s）被拒绝 code=%d（查群成员资格，坑 2）\n", i+1, maskName(line.From), resp.GetCode())
			failN++
		default:
			fmt.Fprintf(os.Stderr, "第 %d 行（%s）受理未知 code=%d\n", i+1, maskName(line.From), resp.GetCode())
			failN++
		}
		time.Sleep(time.Duration(*delayMs) * time.Millisecond)
	}

	fmt.Printf("=== 造数完成 ===\n总行数: %d, type=7 受理成功: %d, 失败: %d\n对账: Mongo im_group_msg_record 按 groupId 计数应增加 %d\n",
		len(script), okN, failN, okN)
	if failN > 0 {
		os.Exit(1)
	}
}

func loadScript(path string) ([]ScriptLine, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var lines []ScriptLine
	if err := json.Unmarshal(data, &lines); err != nil {
		return nil, fmt.Errorf("剧本非合法 JSON 数组: %w", err)
	}
	for i, l := range lines {
		if l.From == "" || l.Text == "" {
			return nil, fmt.Errorf("剧本第 %d 行缺 from 或 text", i+1)
		}
	}
	return lines, nil
}

func atList(atBot bool, uid uint64) []uint64 {
	if !atBot {
		return nil
	}
	return []uint64{uid}
}

// dialSeed 建 WS 连接并启动单读取循环（每连接同时最多一条在途，由顺序发送保证）。
func dialSeed(target string, token string, uid int64) (*seedConn, error) {
	url := fmt.Sprintf("ws://%s/websocket?userId=%d", target, uid)
	header := map[string][]string{
		"token": {token},
		"uid":   {fmt.Sprintf("%d", uid)},
	}
	conn, _, err := websocket.DefaultDialer.Dial(url, header)
	if err != nil {
		return nil, err
	}
	sc := &seedConn{uid: uid, resp: make(chan *pb.ImProtoResponse, 8)}
	conn.SetReadLimit(64 * 1024)
	go func() {
		defer close(sc.resp)
		for {
			_, data, err := conn.ReadMessage()
			if err != nil {
				return
			}
			resp := &pb.ImProtoResponse{}
			if err := proto.Unmarshal(data, resp); err != nil {
				continue
			}
			if resp.GetType() == pb.MsgType_GROUP_SEND {
				select {
				case sc.resp <- resp:
				default:
				}
			}
		}
	}()
	sc.conn = conn
	return sc, nil
}

func (sc *seedConn) send(frame []byte) error {
	return sc.conn.WriteMessage(websocket.BinaryMessage, frame)
}

func (sc *seedConn) waitResponse(timeoutMs int) (*pb.ImProtoResponse, error) {
	select {
	case resp, open := <-sc.resp:
		if !open {
			return nil, fmt.Errorf("连接已关闭")
		}
		return resp, nil
	case <-time.After(time.Duration(timeoutMs) * time.Millisecond):
		return nil, fmt.Errorf("等待超时 %dms", timeoutMs)
	}
}

// maskName 日志脱敏：只留前 3 位（与压测侧"日志不见凭据"纪律同源）。
func maskName(name string) string {
	r := []rune(name)
	if len(r) <= 3 {
		return string(r)
	}
	return string(r[:3]) + "***"
}
