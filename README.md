简体中文 | [English](./README_EN.md) | [日本語](./README_JA.md) | [العربية](./README_AR.md) | [Español](./README_ES.md) | [Русский](./README_RU.md)

# OkIM

> 从零到一搭起来的生产级即时通讯系统：Spring Cloud 微服务 + Flutter 全端（SDK / App / 管理后台）+ AI 助手。
> 本仓库是同名新书（清华大学出版社，撰写中）的全十二章配套代码。

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](./LICENSE)
![Java](https://img.shields.io/badge/Java-17-orange)
![Spring Boot](https://img.shields.io/badge/Spring%20Boot-3.x-brightgreen)
![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B)

> 关于名字：项目原名 XZLL-IM，现更名 **OkIM**。子目录保留 `xzll-im-*` 命名，代码内组件（`OkColors` / `OkRadius` / `OkSheet`…）沿用 Ok 前缀。

## 它能做什么

- **单聊 / 群聊**：已读回执（单聊精确到条、群聊水位线）、消息漫游、离线同步、转发/合并转发、@提醒
- **朋友圈**：微信级重做——九宫格发图、时间格式、点赞墙、楼层式评论、sticky 评论栏
- **音视频通话**：WebRTC 信令 + 健壮性治理（断网重连、来电冲突、通话质量）
- **发现页**：附近的人（定位上报 + 距离筛选）、打招呼（接受/拒绝）、话题、扫一扫
- **AI 助手**：会话总结、任务执行轨迹、RAG 知识库，配套评测数据集与独立复核驱动的迭代流程
- **管理后台**：用户/群/内容治理全流程
- **压测全家桶**：Gatling 仿真 + Go 压测平台（编组、实时驾驶舱、ledger 档案），十万在线 + 15K 单聊混合场景
- **安全治理**：服务间内部密钥（fail-closed 过滤器）、越权修复（IDOR）、密钥环境变量化
- **CI/CD**：GitLab 流水线 push 即部署（validate → test → build → deploy，约 10 分钟全链）

## 仓库结构

| 目录 | 说明 | 主要技术 |
|---|---|---|
| `xzll-im-server` | 服务端：网关 / 认证 / 业务 / 连接 / 社交 / 控制台 + 压测模块 | Java 17、Spring Boot 3、Spring Cloud、Netty、RocketMQ、MySQL、MongoDB、Redis、Nacos |
| `xzll-im-flutter-sdk` | Flutter IM SDK（协议、连接管理、本地存储、已读回执） | Dart、protobuf、sqflite |
| `xzll-im-flutter-client` | Flutter 客户端 App（聊天、朋友圈、音视频、AI 助手） | Flutter 3、GetX |
| `xzll-im-console-web` | 管理后台前端 | Vue 3、Vite |
| `xzll-im-ai-service` | AI 服务（助手任务队列、RAG、模型接入） | Python、FastAPI、MongoDB |

## 架构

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

## 快速开始

> 完整的一键 all-in-one 部署脚本整理中，当前按子目录分步部署。

```bash
# 1. 服务端（需先准备 .env：Nacos/Redis/Mongo/内部密钥等，模板见各 compose 文件）
cd xzll-im-server
docker compose up -d

# 2. AI 服务
cd xzll-im-ai-service
cp .env.example .env   # 填入模型配置
# 3. 客户端
cd xzll-im-flutter-client
flutter run
```

## 历程

2024 年 5 月立项，纯手搓一年半；2025 年项目沉寂，陷入"做完了，然后呢"的迷茫；2026 年初全面拥抱 AI 协作，边写书边把系统重构为微服务 + AI 助手形态；2026 年 10 月十二章完结，兑现旧仓库"重新开源"的承诺。**完整故事：[STORY.md](./STORY.md)**。

## 配套资料

- 📖 **同名新书**（清华大学出版社·撰写中）：十二章覆盖从协议设计、单聊群聊、音视频、安全审计、压测到 AI 助手的完整演进
- 💬 **公众号**：蝎子莱莱爱打怪

## License

[Apache-2.0](./LICENSE)。商业授权、私有化部署与技术支持请通过公众号联系。
