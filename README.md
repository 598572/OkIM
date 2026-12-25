<p align="center">
简体中文 · <a href="./README_EN.md">English</a> · <a href="./README_JA.md">日本語</a> · <a href="./README_AR.md">العربية</a> · <a href="./README_ES.md">Español</a> · <a href="./README_RU.md">Русский</a>
</p>

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM：生产级全栈分布式 IM 与 LangGraph/RAG AI 消息助手，15 万长连接、2.2 万条/s 单聊稳态压测与 29 项 AI 安全修复闭环">
</p>

<p align="center">
  <a href="https://github.com/598572/OkIM/tree/v2"><img src="https://img.shields.io/badge/配套版本-v2-0F766E?style=flat-square" alt="本书配套版本 v2"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/许可-社区学习版-334155?style=flat-square" alt="社区学习版：非商业学习免费，商业使用需授权"></a>
  <img src="https://img.shields.io/badge/Backend-Java%2021%20%7C%20Netty%20%7C%20gRPC-0D9488?style=flat-square" alt="Java 21 Netty gRPC">
  <img src="https://img.shields.io/badge/AI-FastAPI%20%7C%20LangGraph%20%7C%20Qdrant-2563EB?style=flat-square" alt="FastAPI LangGraph Qdrant">
  <img src="https://img.shields.io/badge/Clients-Flutter%20%7C%20Vue%203-475569?style=flat-square" alt="Flutter and Vue 3">
</p>

<p align="center">
  <a href="#showcase">产品界面</a> ·
  <a href="#benchmarks">实测与安全</a> ·
  <a href="#architecture">系统架构</a> ·
  <a href="#book">配套专著</a> ·
  <a href="#quickstart">快速启动</a> ·
  <a href="#source-map">源码导航</a> ·
  <a href="https://gitee.com/xzll-gitee/OkIM">Gitee 镜像</a>
</p>

---

**OkIM 是一套面向生产级工程标准持续迭代的全栈分布式即时通讯（IM）+ AI 应用项目**。它将高并发单聊/群聊、朋友圈社交、WebRTC 音视频与 **LangGraph + Qdrant RAG 智能消息助手**整合在同一套真实业务中，涵盖 Java 21 微服务、自研 Flutter SDK 与客户端、Vue 3 管理后台以及 Python AI 服务。

本项目也是清华大学出版社专著 **《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》**（预计 2026 年 12 月底出版）的完整配套源码：从存量 V1 出发，通过 AI 全链路协作完成需求取证、规格驱动开发、跨端交付、17 轮性能压测调优、多角色 AI 安全审查与 CI/CD 持续发布，最终演进至当前开源的 `v2`。

---

<a id="showcase"></a>
## 产品界面展示

<p align="center">
  <img src="./assets/readme/showcase.webp" width="100%" alt="OkIM 真实产品界面展示：最近会话列表、朋友圈图文互动，以及 Vue 3 数据看板与管理后台">
</p>

> 以上为 2026 年 9 月实战中的真实运行界面（测试账号与测试数据，后台用户数为测试数据规模）。

| 业务域 | 已落地核心能力 |
| :--- | :--- |
| **消息与关系** | 单聊、群聊、好友申请与关系管理、撤回、转发、多端已读回执、离线消息同步 |
| **社交与音视频** | 朋友圈九宫格图文、点赞与评论、话题、附近的人、WebRTC / LiveKit 单聊与群聊音视频信令 |
| **AI 消息助手** | 会话分段总结、基于历史消息的带来源连续问答、待办候选提取与人工确认闭环 |
| **管理与风控治理** | 数据看板、用户/群/消息管理、敏感词检测、举报处理、封禁与 AI 任务治理 |

---

<a id="benchmarks"></a>
## 硬核实测：性能压测、AI 助手与安全闭环

### 1. 冻结基线压测成绩单

> 测试环境：ESXi 单实例冻结基线（接入层 `im-connect` 与业务层 `im-business` 各 1 实例、RocketMQ 单 Broker，Go 自研压测器双机发压、256 字节消息正文）。结果严格限定于该测试条件。

| 压测场景 | 实测指标 | 稳定性与一致性 |
| :--- | :--- | :--- |
| **单聊高吞吐（稳态 5 分钟）** | 上行 **2.2 万条/s** · 确认 P99 `255 / 231 ms` · 送达 P99 `274 / 253 ms` | 零消息缺失，落库 1:1 |
| **长连接稳态承载** | **15 万**长连接同时在线 | 异常断开 `0` |
| **50% 重连风暴** | 5 万连接同时断开后 **40.2 s** 全部恢复 | 服务平稳无雪崩 |
| **30 分钟耐力跑** | 10K msg/s 持续 30 分钟，累计 **1,830 万条**消息 | `Missing = 0`，落库 1:1 |
| **复合高负载场景** | 15 万连接叠加 15K/s 单聊（送达 P99 `228 ms`）；15 万连接叠加 ~5 万/s 群聊下行投递（送达 P99 `495 ms`） | 零异常掉线，落库 1:1 |

### 2. RAG 与 AI 消息助手（生产级边界设计）

- **业务与 AI 职责解耦**：Java 服务端严格把控身份鉴权、群/会话访问权限边界与业务任务状态；Python（FastAPI）专注模型调用、检索与异步编排。
- **双路召回与重排**：基于 **LangGraph** 编排会话总结与多步任务流，结合 **Qdrant** 落地**向量 + 关键词双路召回与 RRF 融合重排**，问答强制附带原消息引用来源，支持待办提取并经人工确认后写入。
- **可量化评测**：建立离线评测集，从回答质量、端到端时延与 Token 成本三个维度对比 4 种检索方案，避免“只看 Demo 效果”。

### 3. 多角色 AI 安全审查与修复闭环

- 使用 OpenCode 组建多角色 AI 安全审查工作流（`lead`、`fix-engineer`、`dynamic-tester` 等），在 6 轮扫描与攻击验证基础上，完成 **29 项安全问题**的闭环修复与探针重放复验（涵盖身份认证、越权、冒名消息与配置加固等）。

> **想看完整推演过程？** 以上 **17 轮压测定位与网关慢请求排查全过程、29 项安全漏洞攻防与修复细节、LangGraph + RAG 检索方案对比评测，以及用 AI 驾驭真实存量项目的工程方法论与思考**，全部系统整理在配套新书 [《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》](#book) 中。

---

<a id="architecture"></a>
## 系统架构与值得读的源码

<p align="center">
  <img src="./assets/readme/architecture.webp" width="100%" alt="OkIM 全链路生产级系统架构图：Flutter App/SDK、Vue 管理后台与 Go 压测器经 Nginx 协议分流进入 im-gateway 和 Netty im-connect，由 Java 21 微服务、RocketMQ、MySQL/MongoDB/Redis/Nacos/MinIO 与 Python FastAPI LangGraph + Qdrant 双路 RAG 引擎协同处理">
</p>

| 核心工程问题 | OkIM 中的落地方式 | 源码直达 |
| :--- | :--- | :--- |
| **消息不丢不重与已读状态** | `clientMsgId` + `msgId` 双 ID 分工，配合回执、重试、Redis Lua 原子去重与读水位线 | [Protobuf 协议](./xzll-im-server/im-common/src/main/proto/message_service.proto) · [SDK 核心](./xzll-im-flutter-sdk/lib/src/core/xzll_im_client.dart) |
| **弱网与断线重连恢复** | 自研 Flutter SDK 维护连接状态机、SQLite 本地库与待发队列，重连后自动续传 | [Flutter SDK](./xzll-im-flutter-sdk/lib/src/) |
| **跨节点长连接路由与削峰** | Nginx 一致性哈希 + Netty 长连接，gRPC 跨节点转发与 RocketMQ 异步处理离线/群发 | [连接服务](./xzll-im-server/im-connect/) · [业务服务](./xzll-im-server/im-business/) |
| **AI 助手如何安全接入业务** | Java 复核会话访问权限，Python/FastAPI + LangGraph + Qdrant 执行检索、总结与评测 | [AI 编排流程](./xzll-im-ai-service/app/flows/) · [AI 服务说明](./xzll-im-ai-service/README.md) |
| **容量验证与一键交付** | Shell + Docker Compose 自动编排 7 个 Java 服务、AI 服务与中间件；Go 压测器生成报告 | [部署目录](./deploy/) · [Go 压测工具](./xzll-im-server/im-stress-test/) |

---

<a id="book"></a>
## 配套技术专著：《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》

**《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》**  
清华大学出版社 · 全书 **13 章 + 附录 A，共 29.6 万字** · **预计 2026 年 12 月底出版**

本书不讲浮于表面的“AI 写玩具 Demo”，而是以 **OkIM 从 V1 到 V2 的真实存量演进**为唯一主线，完整复盘工程师如何把 AI 协作落进复杂系统的每一个关键环节：

| 章节模块 | 核心内容（全部基于本仓库真实实践） |
| :--- | :--- |
| **第 1—4 章｜理解项目与系统取证** | 六条 AI 工程原则、Skill/Hook/MCP/Subagent/Workflow 协作机制、项目地图、只读源码分析 Skill 与“人操作 + AI 取证”体检 |
| **第 5—7 章｜规格驱动与跨端开发** | OpenSpec 规格驱动开发（SDD）、群权限与群已读、动态工作流交付 WebRTC/LiveKit 音视频、Flutter App 与 Vue 后台持续打磨 |
| **第 8—10 章｜压测、安全与持续交付** | **17 轮冻结基线压测与排障全过程**、**多角色 AI 安全审查与 29 项隐患闭环修复**、GitLab CI/CD 无头审查与持续流量发布验证 |
| **第 11—13 章｜AI 应用落地与工程思考** | 大模型/RAG/MCP/Agent 工程基石、**LangGraph + Qdrant 双路召回消息助手实战与评测**，以及 AI 时代的提效衡量与工程师思考 |

> 随书配套资料库（含源码分析 Skill、取证 MCP、压测/安全脚本与按章源码索引，免费开放）将随新书上市同步公开。

---

<a id="quickstart"></a>
## 快速开始

### 1. 拉取本书配套版本 `v2`

`v2` 固定对应书中 V1 → V2 的终态版本；`main` 持续承接后续演进：

```bash
git clone --branch v2 https://github.com/598572/OkIM.git
cd OkIM
```

国内访问可使用 Gitee 镜像：`git clone --branch v2 https://gitee.com/xzll-gitee/OkIM.git`

### 2. 一键部署服务端（Linux x86_64）

> 环境要求：Docker 20.10+（含 Compose v2）、**JDK 21、Maven 3.8+**、Git、OpenSSL，建议至少 8 GB 内存与 20 GB 磁盘，并放通 **8090** 端口。

```bash
sudo ./deploy/install.sh --mode docker
```

脚本会自动生成 `deploy/.env` 与随机服务间密钥，编译并启动 7 个 Java 服务、Python AI 服务、中间件及 Nginx 统一入口（支持 systemd 时自动注册 `okim.service`）。配置项见 [`deploy/env.example`](./deploy/env.example)。

### 3. 验证服务并构建客户端

```bash
# 1）查看容器状态与业务日志
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml ps
sudo docker logs -f okim-business

# 2）检查 HTTP 统一入口（HTTP 与 WebSocket 共用 8090 端口）
curl -X POST http://127.0.0.1:8090/im-auth/verify/code/send \
  -H 'Content-Type: application/json' \
  -d '{"phone":"13800000000"}'
```

构建 Android 客户端（需 Flutter 环境，Dart SDK `>=3.9.0 <4.0.0`）：

```bash
cd xzll-im-flutter-client
flutter pub get
# 将 192.168.1.100 替换为手机可访问的服务器 IP
flutter build apk --dart-define=ENVIRONMENT=dev \
  --dart-define=HOST=192.168.1.100 \
  --dart-define=HTTP_PORT=8090 --dart-define=WS_PORT=8090
```

编译参数见 [客户端环境配置](./xzll-im-flutter-client/lib/constant/app_config_env.dart)；Vue 3 管理后台位于 [`xzll-im-console-web/`](./xzll-im-console-web/)（代理配置见 [`vite.config.ts`](./xzll-im-console-web/vite.config.ts)）。

<details>
<summary><strong>AI 助手：接入真实大模型与向量检索</strong></summary>

默认 `fake` 模型用于离线协议与流程联调。体验真实消息总结、RAG 问答与待办提取时，在 `deploy/.env` 中配置兼容 OpenAI 接口的模型服务：

```dotenv
AI_CHAT_PROVIDER=openai_compat
AI_CHAT_BASE_URL=https://api.your-llm.com/v1
AI_CHAT_API_KEY=your-api-key
AI_CHAT_MODEL=your-model-name
```

随后重建 AI 服务容器：

```bash
sudo docker compose -p okim --env-file deploy/.env \
  -f deploy/docker-compose.okim.yml up -d --force-recreate okim-ai
```

向量检索需按 [`xzll-im-ai-service/.env.example`](./xzll-im-ai-service/.env.example) 配置 Embedding 模型，详见 [AI 服务说明](./xzll-im-ai-service/README.md)。

</details>

<details>
<summary><strong>运行管理、native 模式与常见问题排查</strong></summary>

Docker 模式下，支持 systemd 的主机可直接启停：

```bash
sudo systemctl start okim
sudo systemctl stop okim
```

如需以 systemd 分别托管 Java 进程，可执行 native 模式：

```bash
sudo ./deploy/install.sh --mode native
```

| 常见问题 | 排查方向 |
| :--- | :--- |
| 镜像拉取失败 | 检查镜像仓库网络与登录态；MinIO 替代镜像见 [`deploy/tools/`](./deploy/tools/) |
| 构建内存不足中断 | 检查可用内存与 swap，预留足够构建资源 |
| 手机端连不上 | 核对服务器 IP、8090 端口、防火墙、同网段及路由器 AP 隔离 |
| 8090 端口占用 | 修改 `deploy/.env` 中 `OKIM_HTTP_PORT` 并同步更新客户端编译参数 |

停止并保留数据卷：

```bash
sudo systemctl disable --now okim
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml down
```

如需彻底清理请先备份数据；`down -v` 会删除数据卷。日志位于 `deploy/logs/`。

</details>

---

<a id="source-map"></a>
## 源码导航

| 模块目录 | 核心职责 | 技术栈 |
| :--- | :--- | :--- |
| [`xzll-im-server`](./xzll-im-server/) | 网关、认证、连接、业务、社交、后台服务、同步与 Go 压测器 | Java 21、Spring Boot 3 / Cloud、Netty、gRPC、RocketMQ、MySQL、MongoDB、Redis |
| [`xzll-im-flutter-sdk`](./xzll-im-flutter-sdk/) | 通信协议、长连接管理、本地消息库、断线重连与回执 | Dart、Protobuf、SQLite |
| [`xzll-im-flutter-client`](./xzll-im-flutter-client/) | 单聊群聊、朋友圈、音视频与 AI 消息助手 App | Flutter、GetX |
| [`xzll-im-console-web`](./xzll-im-console-web/) | 数据看板与后台风控治理 | Vue 3、Vite、Element Plus |
| [`xzll-im-ai-service`](./xzll-im-ai-service/) | 模型调用、双路检索、任务编排、回调与评测 | Python、FastAPI、LangGraph、Qdrant、MongoDB |

> OkIM 原名 `xzll-im`，子目录延续 `xzll-im-*` 命名。项目从个人兴趣起步到引入 AI 全链路协作的完整历程见 [STORY.md](./STORY.md)。

---

## 交流、贡献与许可

- **技术专栏与 IM 讨论**：知识星球 [**「蝎子莱莱爱打怪·AI与IM学习」**](https://t.zsxq.com/Vvopc) —— 持续连载 **分布式 IM 架构实战系列** 与 AI 工程实战复盘，设有专门的 **IM 架构与源码讨论话题**，支持直接提问交流；公开文章同步于微信公众号「蝎子莱莱爱打怪」与 [稀土掘金](https://juejin.cn/user/1239904847403927/posts)；作者微信 `h15230853779`（添加微信也可拉你进技术交流群一起讨论）。
- **延伸开源**：AI 编程与 Agent 工程中文指南仓 [xzll-allin-ai](https://github.com/598572/xzll-allin-ai)（12 大专题、150+ 篇实战文档）。
- **参与贡献**：欢迎提交 [Issue](https://github.com/598572/OkIM/issues) 或 [PR](https://github.com/598572/OkIM/pulls)，请附复现步骤、相关日志与验证结果；协议或架构级调整建议先开 Issue 讨论。
- **许可协议**：本项目采用 [《OkIM 社区学习版许可协议》](./LICENSE)，免费用于非商业学习、教学、研究与实验；商业使用须事先取得作者书面授权。第三方组件声明见 [NOTICE.md](./NOTICE.md)。商业授权、私有化部署与技术支持可通过上述微信或公众号联系作者。

<details>
<summary>微信扫码加入知识星球「蝎子莱莱爱打怪·AI与IM学习」（含 IM 讨论与答疑）</summary>
<br />
<p align="left">
  <a href="https://t.zsxq.com/Vvopc">
    <img src="./assets/readme/zsxq-qr.jpg" width="180" alt="知识星球二维码：蝎子莱莱爱打怪·AI与IM学习">
  </a>
</p>
</details>
