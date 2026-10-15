<p align="center">
简体中文 | <a href="./README_EN.md">English</a> | <a href="./README_JA.md">日本語</a> | <a href="./README_AR.md">العربية</a> | <a href="./README_ES.md">Español</a> | <a href="./README_RU.md">Русский</a>
</p>

<h1 align="center">OkIM</h1>

<p align="center">
从零到一搭起来的生产级即时通讯系统：Spring Cloud 微服务 + Flutter 全端（SDK / App / 管理后台）+ AI 助手<br>
《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》配套源码
</p>

## 本书配套版本

OkIM是《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》的配套项目。书中以已有的V1为起点，逐步演进到V2；Git标签`v2`固定保存本书完成时的V2终态。

跟随本书学习完整项目时，请下载`v2`标签或使用随书源码包。后续功能将在这一版本基础上继续迭代，默认分支随开发推进更新；`v2`标签保留不动。各章过程中的源码快照、配置与实践材料，按随书资料的`repos/branches.md`选择。

<p align="center">
<a href="https://github.com/598572/OkIM/stargazers"><img src="https://img.shields.io/github/stars/598572/OkIM?style=for-the-badge&logo=github" alt="Stars"></a>
<a href="https://github.com/598572/OkIM/network/members"><img src="https://img.shields.io/github/forks/598572/OkIM?style=for-the-badge&logo=github" alt="Forks"></a>
<a href="https://github.com/598572/OkIM/issues"><img src="https://img.shields.io/github/issues/598572/OkIM?style=for-the-badge&logo=github" alt="Issues"></a>
<a href="./LICENSE"><img src="https://img.shields.io/badge/License-Community%20Learning-blue?style=for-the-badge" alt="License"></a>
<img src="https://img.shields.io/badge/Java-17-orange?style=for-the-badge&logo=openjdk&logoColor=white" alt="Java 17">
<img src="https://img.shields.io/badge/Spring%20Boot-3.x-brightgreen?style=for-the-badge&logo=springboot&logoColor=white" alt="Spring Boot 3">
<img src="https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter 3">
</p>

<p align="center">
<img src="https://img.shields.io/badge/Netty-长连接-green" alt="Netty">
<img src="https://img.shields.io/badge/RocketMQ-消息队列-orange" alt="RocketMQ">
<img src="https://img.shields.io/badge/MongoDB-分片集群-47A248?logo=mongodb&logoColor=white" alt="MongoDB">
<img src="https://img.shields.io/badge/Redis-哨兵-DC382D?logo=redis&logoColor=white" alt="Redis">
<img src="https://img.shields.io/badge/Protobuf-二进制协议-blue" alt="Protobuf">
<img src="https://img.shields.io/badge/WebRTC-音视频-333333?logo=webrtc&logoColor=white" alt="WebRTC">
<img src="https://img.shields.io/badge/GetX-状态管理-8A2BE2" alt="GetX">
<img src="https://img.shields.io/badge/FastAPI-AI服务-009688?logo=fastapi&logoColor=white" alt="FastAPI">
</p>

> 关于名字：项目原名 XZLL-IM，现更名 **OkIM**。子目录保留 `xzll-im-*` 命名，代码内组件（`OkColors` / `OkRadius` / `OkSheet`…）沿用 Ok 前缀。

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM：一条命令跑起一整套生产级即时通讯；右侧对话示意展示注册、登录、好友、消息全链验证与已读回执">
</p>

<p align="center">🔗 国内镜像：<a href="https://gitee.com/xzll-gitee/OkIM">gitee.com/xzll-gitee/OkIM</a>（与 GitHub 同步更新）</p>

## ✨ 它能做什么

- **单聊 / 群聊**：已读回执（单聊精确到条、群聊水位线）、消息漫游、离线同步、转发/合并转发、@提醒
- **朋友圈**：微信级重做——九宫格发图、时间格式、点赞墙、楼层式评论、sticky 评论栏
- **音视频通话**：WebRTC 信令 + 健壮性治理（断网重连、来电冲突、通话质量）
- **发现页**：附近的人（定位上报 + 距离筛选）、打招呼（接受/拒绝）、话题、扫一扫
- **AI 助手**：会话总结、任务执行轨迹、RAG 知识库，配套评测数据集与独立复核驱动的迭代流程
- **管理后台**：用户/群/内容治理全流程
- **压测全家桶**：Gatling 仿真 + Go 压测平台（编组、实时驾驶舱、ledger 档案），十万在线 + 15K 单聊混合场景
- **安全治理**：服务间内部密钥（fail-closed 过滤器）、越权修复（IDOR）、密钥环境变量化
- **CI/CD**：GitLab 流水线 push 即部署（validate → test → build → deploy，约 10 分钟全链）

## 🚀 快速开始

> 一键部署已完成 Linux 实机全链验证（注册 → 登录 → 好友 → 真机消息，全链落库推送 ✓）。

### 环境要求

| 项 | 要求 |
|---|---|
| 系统 | Linux x86_64（实机验证环境：CentOS 7 + Docker 26） |
| Docker | 20.10+，含 Compose v2 插件 |
| 构建工具 | JDK 21 + Maven 3.8+（首次构建服务镜像用） |
| 资源 | 内存 ≥8G（不足时脚本自动创建 4G swap）、磁盘 ≥20G |
| 端口 | 仅对外发布 **8090**，其余 21 个服务走内部网络 |

### 一键部署（Docker 模式，默认）

```bash
# 国内建议从 Gitee 克隆（GitHub 同步同版本）
git clone --branch v2 https://gitee.com/xzll-gitee/OkIM.git && cd OkIM
sudo ./deploy/install.sh
```

脚本自动完成以下步骤，全程无需人工干预：

1. 生成 `deploy/.env`（三把服务间密钥自动随机化，权限 600）
2. Maven 打包并构建 8 个服务镜像（7 个 Java + 1 个 AI 服务）
3. 启动全栈 22 个容器：9 中间件 + 8 应用 + 4 个一次性初始化 + nginx 入口
4. 自动初始化数据：导入 Nacos 配置种子（9 个配置）、创建 9 个 MQ topic、建 Mongo 索引、建 MinIO bucket
5. 注册 systemd（`okim.service`）并等待入口端口就绪

> ⏱️ 首次部署约 10~25 分钟（拉取基础镜像 + Maven 依赖下载），之后增量重建 3~5 分钟。

### 部署完成后

```bash
systemctl start okim              # 启动整栈
systemctl stop okim               # 停止整栈
docker logs -f okim-business      # 跟踪单个服务日志
docker compose -p okim ls         # 查看项目状态
```

- **服务入口**：`http://<本机IP>:8090`（HTTP 与 WebSocket 同端口，nginx 唯一对外）
- **全链探针**（返回 `"code":1` 即链路健康）：

```bash
curl -X POST http://127.0.0.1:8090/im-auth/verify/code/send \
     -H 'Content-Type: application/json' -d '{"phone":"13800000000"}'
```

- **应用日志**：`deploy/logs/<服务名>/`，或 `docker logs okim-<服务名>`

### 无 Docker 主机？native 模式

```bash
sudo ./deploy/install.sh --mode native
```

基础设施仍以容器运行（端口只发布到 127.0.0.1），7 个 Java 服务以 `okim-*.service` 裸跑 systemd，`systemctl start okim.target` 一键拉起、单服务可单独 restart。

### AI 助手接入真实模型

默认使用 `fake` 离线模型，**开箱即用**（无需任何 API Key）。接入真实大模型只需改 `deploy/.env`：

```bash
AI_CHAT_PROVIDER=openai_compat
AI_CHAT_BASE_URL=https://api.your-llm.com/v1
AI_CHAT_API_KEY=sk-xxxx
AI_CHAT_MODEL=your-model-name
```

改完重建 AI 容器：`docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml up -d --force-recreate okim-ai`

### 常见问题

| 现象 | 处理 |
|---|---|
| minio 镜像拉取 401（quay.io 已强制登录） | 用 `deploy/tools/Dockerfile.minio-native` 自建镜像，`.env` 设 `OKIM_MINIO_IMAGE=okim-minio:latest` |
| 构建时机身卡死 | 内存 <8G 触发，脚本已自动建 swap；老机器建议先手动加 swap |
| 真机 App 连不上 | 检查服务器防火墙放行 8090；路由器 AP 隔领会拦截手机访问服务器 |
| 端口 8090 被占 | `.env` 改 `OKIM_HTTP_PORT` 后重新 `up -d okim-nginx` |

### 客户端与卸载

- **客户端**：Flutter 构建（`cd xzll-im-flutter-client && flutter build apk`），服务器地址在 `lib/constant/app_config_env.dart` 配置后重新打包；
- **卸载**：`systemctl disable --now okim && docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml down -v`（`-v` 会一并删除数据卷，谨慎）。

## 🏆 技术亮点

> IM 的"欺骗性"在于看起来人人都能写，Demo 和生产级系统之间的差距，可能比 Java 和 JavaScript 的差距还大。这张表是两年踩坑换来的核心设计。

**消息可靠性**

| 难题 | 难在哪 | 解法 |
|---|---|---|
| 消息不丢 | 网络抖动、服务重启、客户端崩溃，任何一环都可能丢 | Redis ZSet 延迟重试队列 + RocketMQ 持久化兜底，5s→30s→300s 渐进重试，超限转离线存储 |
| 消息重复 | 重试、重传、断线重连都会产生副本 | 双 ID 设计：`clientMsgId`（UUID）客户端去重 + `msgId`（雪花算法）服务端排序 |
| 已读回执风暴 | 逐条 ACK 打爆带宽 | 水位线机制：只发一个 `lastReadMsgId`，服务端批量标记，一条指令搞定 |

**连接与状态**

| 难题 | 难在哪 | 解法 |
|---|---|---|
| 断线重连 | 移动端 WiFi↔4G 频繁切换，重连不能丢消息 | 指数退避自动重连（1s→30s）+ 待发队列 `_pendingSends` 重连后自动 flush |
| 在线状态漂移 | 用户连在节点 A，节点 B 还以为他在线 | Netty IdleStateHandler 心跳 + stale channel 定时清理 |

**协议与投递**

| 难题 | 难在哪 | 解法 |
|---|---|---|
| 协议开销 | JSON 体积大、解析慢，高频场景是瓶颈 | Protobuf 信封模式 + 字段级优化：`fixed64` 存雪花 ID、`bytes` 存 UUID、chatId 动态计算不传输 |
| 跨节点投递 | 收发双方不在同一台连接节点 | 三层路由：本地直推 → gRPC 跨节点转发 → 离线推拉结合（通知轻推 + 打开按需拉） |
| 群消息广播 | 500 人群一条消息全员送达 | RocketMQ 广播消费，每个 im-connect 只推本地在线成员，读扩散只存一份 |

## 📂 仓库结构

| 目录 | 说明 | 主要技术 |
|---|---|---|
| `xzll-im-server` | 服务端：网关 / 认证 / 业务 / 连接 / 社交 / 控制台 + 压测模块 | Java 17、Spring Boot 3、Spring Cloud、Netty、RocketMQ、MySQL、MongoDB、Redis、Nacos |
| `xzll-im-flutter-sdk` | Flutter IM SDK（协议、连接管理、本地存储、已读回执） | Dart、protobuf、sqflite |
| `xzll-im-flutter-client` | Flutter 客户端 App（聊天、朋友圈、音视频、AI 助手） | Flutter 3、GetX |
| `xzll-im-console-web` | 管理后台前端 | Vue 3、Vite |
| `xzll-im-ai-service` | AI 服务（助手任务队列、RAG、模型接入） | Python、FastAPI、MongoDB |

## 🏛️ 架构

```mermaid
flowchart LR
    subgraph 客户端
        A[Flutter App]
        B[Console Web]
    end
    A -->|HTTPS / WebSocket| G[im-gateway<br/>网关+RBAC]
    B --> G
    G --> AUTH[im-auth<br/>认证]
    G --> BIZ[im-business<br/>业务逻辑]
    G --> SOC[im-social<br/>朋友圈/社交]
    G --> CON[im-console<br/>后台服务]
    BIZ <-->|RocketMQ| CONN[im-connect<br/>长连接推送]
    BIZ --> DB[(MySQL / MongoDB / Redis)]
    SOC --> DB
    BIZ -.->|内部密钥调用| AI[im-ai-service<br/>AI 助手]
    AI --> AIDB[(AI MongoDB)]
```


## 🗺️ 路线图

- [x] monorepo 聚合重构 + 六语 README
- [x] 一键部署 `deploy/install.sh`（Docker / systemd 双模式）
- [x] 一键部署 Linux 全链实机验证（注册 / 登录 / 好友 / 真机消息 ✓）
- [ ] 真机截图与演示动图
- [ ] uniapp SDK
- [ ] 英文文档体系补全

## 📜 历程

2024 年 5 月立项，纯手搓一年半；2025 年项目沉寂，陷入"做完了，然后呢"的迷茫；2026 年初全面拥抱 AI 协作，边写书边把系统重构为微服务 + AI 助手形态；2026 年 10 月全书完成，以OkIM之名提供本书配套源码。**完整故事：[STORY.md](./STORY.md)**。

## 🤝 参与贡献

Issue 与 PR 都欢迎。提交前请确保 `flutter analyze` / `mvn test` 通过；涉及架构与协议的改动，请先开 Issue 讨论。

## ⭐ Star 历史

[![Star History Chart](https://api.star-history.com/svg?repos=598572/OkIM&type=Date)](https://star-history.com/#598572/OkIM&Date)

## 📮 社区与配套

- 💬 **公众号**：蝎子莱莱爱打怪
- 📝 **技术长文**：[掘金主页](https://juejin.cn/user/1239904847403927/posts)（IM 干货系列 + AI 协作实践）
- 📖 **配套书籍**（清华大学出版社）：全书十三章覆盖协议设计、单聊群聊、音视频、安全审计、压测到 AI 助手的完整演进

## 📄 License

本项目采用《OkIM社区学习版许可协议》，免费用于非商业学习、教学、研究和实验；本许可覆盖内容的商业使用须事先取得作者书面授权。完整条款见LICENSE，第三方材料说明见OkIM仓库根目录NOTICE.md。商业授权、私有化部署与技术支持，可联系作者微信h15230853779或公众号“蝎子莱莱爱打怪”。
