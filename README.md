<p align="center">
简体中文 · <a href="./README_EN.md">English</a> · <a href="./README_JA.md">日本語</a> · <a href="./README_AR.md">العربية</a> · <a href="./README_ES.md">Español</a> · <a href="./README_RU.md">Русский</a>
</p>

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM：聊天、社交、音视频与 AI 助手；Java 服务端、Flutter SDK 与 App、Vue 管理后台、Python AI 服务组成一套全栈 IM 项目">
</p>

**OkIM 是一套持续迭代的全栈即时通讯项目**，将单聊群聊、朋友圈、音视频和 AI 消息助手放在同一套业务中。你可以运行完整项目，也可以沿着一条消息的发送、投递、存储和已读过程，学习各端怎样协作。

这是《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》的配套源码：从已有 V1 出发，用 AI 协作推进需求、开发、测试、压测、安全审查与交付，形成书中的 V2。

<p align="center">
<a href="https://github.com/598572/OkIM/tree/v2"><img src="https://img.shields.io/badge/配套版本-v2-7C3AED?style=flat-square" alt="本书配套版本 v2"></a>
<a href="./LICENSE"><img src="https://img.shields.io/badge/许可-社区学习版-4B5563?style=flat-square" alt="社区学习版：非商业学习免费，商业使用需授权"></a>
</p>

<p align="center">
<a href="#showcase">实际界面</a> · <a href="#engineering">工程设计</a> · <a href="#quickstart">开始运行</a> · <a href="#source-map">源码导航</a> · <a href="https://github.com/598572/xzll-ai-im-book-companion">随书资料</a> · <a href="https://gitee.com/xzll-gitee/OkIM">Gitee 镜像</a>
</p>

<a id="showcase"></a>
## 从产品界面看项目

<p align="center">
  <a href="./assets/readme/chat.png"><img src="./assets/readme/chat.png" width="280" alt="单聊界面：消息、已读标记与通话记录"></a>
  &nbsp;&nbsp;
  <a href="./assets/readme/moments.png"><img src="./assets/readme/moments.png" width="280" alt="朋友圈界面：九宫格图片、点赞与评论回复"></a>
</p>

<p align="center">单聊与通话记录 · 朋友圈图文互动（点击查看原图）</p>

<details>
<summary><strong>查看 Vue 管理后台：数据看板与业务管理</strong></summary>

<img src="./assets/readme/console.png" width="100%" alt="OkIM 管理后台：数据看板，以及用户、消息、群、话题、举报和 AI 管理入口">

</details>

以上为 2026 年 9 月实战中的真实界面，使用测试账号与测试数据；当前界面随项目迭代更新。后台展示的用户总数是测试数据规模。

| 你能体验什么 | 已有功能 |
|---|---|
| **消息与关系** | 单聊、群聊、好友管理、撤回、转发、已读状态、离线消息同步 |
| **社交与互动** | 朋友圈图文、点赞与评论、话题、附近的人、打招呼 |
| **音视频通话** | 音视频呼叫、群通话信令，以及通话状态与异常处理 |
| **AI 消息助手** | 会话总结、历史消息问答、待办候选提取，保留原消息引用供用户核对 |
| **管理与治理** | 用户、群、消息、举报、封禁、话题和 AI 任务管理 |

<a id="engineering"></a>
## 值得读源码的地方

这些功能依赖连接、协议、状态与数据存储的配合。下面这些问题，可以直接在仓库中找到实现：

| 工程问题 | 项目中的处理方式 | 从哪里读 |
|---|---|---|
| **发送、重试、已读如何串起来** | `clientMsgId` 与 `msgId` 分工，配合回执、重试和读水位线处理消息状态 | [消息协议](./xzll-im-server/im-common/src/main/proto/message_service.proto) · [SDK 核心](./xzll-im-flutter-sdk/lib/src/core/xzll_im_client.dart) |
| **网络切换后怎样继续聊天** | SDK 维护连接生命周期、本地消息库和待发队列，重连后继续处理待发消息 | [Flutter SDK](./xzll-im-flutter-sdk/lib/src/) |
| **不同连接节点怎样投递消息** | Netty 长连接、节点间转发、RocketMQ 和离线消息处理共同组织投递 | [连接服务](./xzll-im-server/im-connect/) · [业务服务](./xzll-im-server/im-business/) |
| **AI 怎样接入已有业务** | Java 管身份、权限和业务任务；Python 管模型调用、检索及任务执行；客户端展示结果和消息引用 | [AI 流程](./xzll-im-ai-service/app/flows/) · [AI 服务说明](./xzll-im-ai-service/README.md) |
| **如何准备运行环境、分析容量** | 部署脚本组织中间件和应用初始化；Go 发压器提供场景配置、指标与报告 | [部署目录](./deploy/) · [压测工具](./xzll-im-server/im-stress-test/) |

**如果你想学习 AI 开发如何进入真实工程**，配套[实战资料库](https://github.com/598572/xzll-ai-im-book-companion)还提供源码分析 Skill、取证 MCP、规格案例、产品打磨工作流、安全审查团队与 CI 配置，方便把方法迁移到自己的项目。

<a id="quickstart"></a>
## 开始运行

### 1. 选择本书配套版本

`v2` 固定保存书中 V1 → V2 的终态；`main` 继续承接后续开发。跟书学习完整项目时使用 `v2`，跟做具体章节时按[章节源码清单](https://github.com/598572/xzll-ai-im-book-companion/blob/main/repos/branches.md)选择历史快照。

```bash
git clone --branch v2 https://gitee.com/xzll-gitee/OkIM.git
cd OkIM
```

也可以从 GitHub 克隆：https://github.com/598572/OkIM.git

### 2. 准备 Linux 服务端环境

| 项目 | 准备条件 |
|---|---|
| 主机 | Linux x86_64；使用 systemd 时可托管整套服务 |
| 容器 | Docker 20.10+、Compose v2 插件，Docker 服务已启动 |
| 构建 | **JDK 21、Maven 3.8+**，以及 Git、OpenSSL |
| 资源 | 建议至少 8 GB 内存、20 GB 可用磁盘，首次构建预留额外内存和依赖下载空间 |
| 网络 | 能下载 Maven 依赖与容器镜像；客户端可访问服务器的 **8090** 端口 |

```bash
sudo ./deploy/install.sh --mode docker
```

安装脚本生成 `deploy/.env` 和三把随机服务间密钥，构建 7 个 Java 服务及 AI 服务镜像，再启动中间件、初始化任务、应用和 nginx 入口。主机有 systemd 时会注册 `okim.service`。**App 和 Vue 管理后台前端分别构建**，见后文入口。

部署配置见 [`deploy/env.example`](./deploy/env.example)。脚本生成的 `deploy/.env` 仅 root 可读写，后续修改时使用 `sudoedit deploy/.env`。手机连接地址通过后文的 `HOST` 编译参数设置；需要对公网提供服务时，先设置自己的中间件凭据、访问控制和 TLS。

### 3. 检查服务，再连接 App

```bash
# 在仓库根目录查看容器状态和业务服务日志
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml ps
sudo docker logs -f okim-business
```

HTTP 与 WebSocket 共用 `http://<服务器IP>:8090` / `ws://<服务器IP>:8090` 入口。可先检查验证码接口是否响应：

```bash
curl -X POST http://127.0.0.1:8090/im-auth/verify/code/send \
  -H 'Content-Type: application/json' \
  -d '{"phone":"13800000000"}'
```

该请求检查验证码接口的连通性。接着在两个客户端中完成注册、登录、添加好友、发送消息并查看已读状态，同时核对服务日志，走完自己的首次业务验证。

在装有 Flutter 的开发机上构建 Android App。当前 Dart SDK 要求为 `>=3.9.0 <4.0.0`，客户端通过本地路径引用同仓 SDK：

```bash
cd xzll-im-flutter-client
flutter pub get
# 将 192.168.1.100 替换为手机可访问的服务器 IP
flutter build apk --dart-define=ENVIRONMENT=dev \
  --dart-define=HOST=192.168.1.100 \
  --dart-define=HTTP_PORT=8090 --dart-define=WS_PORT=8090
```

编译参数见[客户端环境配置](./xzll-im-flutter-client/lib/constant/app_config_env.dart)。Vue 管理后台从 [`xzll-im-console-web/`](./xzll-im-console-web/) 单独启动，开发代理配置位于 [`vite.config.ts`](./xzll-im-console-web/vite.config.ts)。

<details>
<summary><strong>AI 助手：接入真实模型</strong></summary>

默认 `fake` 模型用于离线协议与故障流程调试。体验真实的消息总结、问答与待办提取时，在 `deploy/.env` 中配置模型服务：

```dotenv
AI_CHAT_PROVIDER=openai_compat
AI_CHAT_BASE_URL=https://api.your-llm.com/v1
AI_CHAT_API_KEY=your-api-key
AI_CHAT_MODEL=your-model-name
```

然后在仓库根目录重建 AI 容器：

```bash
sudo docker compose -p okim --env-file deploy/.env \
  -f deploy/docker-compose.okim.yml up -d --force-recreate okim-ai
```

向量检索还需按 [`xzll-im-ai-service/.env.example`](./xzll-im-ai-service/.env.example) 配置嵌入模型。Java 业务权限与 Python 执行流程的分工见 [AI 服务说明](./xzll-im-ai-service/README.md)。

</details>

<details>
<summary><strong>运行管理、native 模式与常见问题</strong></summary>

Docker 模式下，有 systemd 的主机可以使用：

```bash
sudo systemctl start okim
sudo systemctl stop okim
```

需要将 Java 服务交给 systemd 分别管理时，在仓库根目录运行：

```bash
sudo ./deploy/install.sh --mode native
```

此模式仍用 Docker 运行基础设施，`okim.target` 用于统一启动 Java 服务；停止或重启某个服务时，操作对应的 `okim-*.service`。AI 服务按其[部署说明](./xzll-im-ai-service/README.md)单独准备。

| 现象 | 检查位置 |
|---|---|
| 镜像拉取失败 | 检查镜像仓库访问与登录状态；MinIO 替代镜像构建文件见 [`deploy/tools/`](./deploy/tools/) |
| 构建因内存不足中断 | 检查内存与 swap，先准备足够资源再构建 |
| 手机连不上 | 核对服务器 IP、8090 端口、防火墙、同网段访问及路由器 AP 隔离设置 |
| 8090 已被占用 | 调整 `deploy/.env` 中的 `OKIM_HTTP_PORT`，同时更新客户端编译参数 |

应用日志位于 `deploy/logs/`，也可以通过 `sudo docker logs okim-<服务名>` 查看。停止 Docker 栈并保留数据卷：

```bash
sudo systemctl disable --now okim
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml down
```

需要彻底清理时，先备份数据；`down -v` 会同时删除数据卷。

</details>

<a id="source-map"></a>
## 源码导航

| 模块 | 职责 | 主要技术 |
|---|---|---|
| [`xzll-im-server`](./xzll-im-server/) | 网关、认证、连接、业务、社交、后台服务与数据同步 | Java 21、Spring Boot 3、Spring Cloud、Netty、RocketMQ、MySQL、MongoDB、Redis |
| [`xzll-im-flutter-sdk`](./xzll-im-flutter-sdk/) | 协议、连接管理、本地消息、重连与回执 | Dart、Protobuf、SQLite |
| [`xzll-im-flutter-client`](./xzll-im-flutter-client/) | 聊天、社交、音视频与 AI 助手界面 | Flutter、GetX |
| [`xzll-im-console-web`](./xzll-im-console-web/) | Web 管理后台 | Vue 3、Vite、Element Plus |
| [`xzll-im-ai-service`](./xzll-im-ai-service/) | 模型调用、检索、助手作业与回调 | Python、FastAPI、LangGraph、MongoDB |

App 的请求入口按协议分流：**HTTP 经 nginx 到网关，WebSocket 经 nginx 到连接服务**。具体路由见 [`deploy/conf/nginx.conf`](./deploy/conf/nginx.conf)。管理后台的开发代理单独连接 `im-console`，默认目标端口为 `8084`，配置见 [`vite.config.ts`](./xzll-im-console-web/vite.config.ts)。

<p align="center">
<img src="./assets/readme/architecture.svg" width="600" alt="OkIM 请求路径：App 的 HTTP 经 nginx 到网关，WebSocket 到连接服务；Vue 开发代理连接管理服务；Java 业务调用 Python AI 服务">
</p>

## 配套资料、交流与贡献

- **随书实战资料**：[GitHub](https://github.com/598572/xzll-ai-im-book-companion) · [Gitee](https://gitee.com/xzll-gitee/xzll-ai-im-book-companion)。按章节获取固定源码、配置、案例、记录和可复用工具。
- **技术文章**：[蝎子莱莱爱打怪的掘金主页](https://juejin.cn/user/1239904847403927/posts)，分享 IM 原理与 AI 工程实践。
- **联系作者**：微信 `h15230853779`；公众号「蝎子莱莱爱打怪」。
- **参与改进**：欢迎提交 [Issue](https://github.com/598572/OkIM/issues) 或 [PR](https://github.com/598572/OkIM/pulls)，附复现步骤、相关日志和验证结果；架构与协议调整先讨论方案。

OkIM 原名 XZLL-IM，子目录保留 `xzll-im-*` 命名。项目从独立开发逐步走向 AI 协作，更多经历见 [STORY.md](./STORY.md)。

<details>
<summary>后续方向</summary>

- uniapp SDK。
- 补充更多产品演示与英文文档。
- 基于本书 `v2` 继续完善功能、体验与工程实践。

</details>

## 许可

本项目采用[《OkIM 社区学习版许可协议》](./LICENSE)，免费用于非商业学习、教学、研究和实验；本许可覆盖内容的商业使用须事先取得作者书面授权。第三方材料见 [NOTICE.md](./NOTICE.md)。商业授权、私有化部署与技术支持，可通过上述微信或公众号联系作者。
