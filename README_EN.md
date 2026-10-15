<p align="center">
<a href="./README.md">简体中文</a> | English | <a href="./README_JA.md">日本語</a> | <a href="./README_AR.md">العربية</a> | <a href="./README_ES.md">Español</a> | <a href="./README_RU.md">Русский</a>
</p>

<h1 align="center">OkIM</h1>

<p align="center">
A production-grade instant messaging system built from scratch: Spring Cloud microservices + full-stack Flutter (SDK / app / admin console) + AI assistant<br>
Companion source code for 《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》
</p>

## Book companion version

The book develops an existing V1 project into V2. The Git tag `v2` preserves the completed V2 state at the end of the book. Use this tag or the companion source archive to study the complete project. Development will continue from this version on the default branch, while `v2` remains fixed. For intermediate chapter snapshots, consult `repos/branches.md` in the companion materials.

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
<img src="https://img.shields.io/badge/Netty-long%20connection-green" alt="Netty">
<img src="https://img.shields.io/badge/RocketMQ-messaging-orange" alt="RocketMQ">
<img src="https://img.shields.io/badge/MongoDB-sharded%20cluster-47A248?logo=mongodb&logoColor=white" alt="MongoDB">
<img src="https://img.shields.io/badge/Redis-sentinel-DC382D?logo=redis&logoColor=white" alt="Redis">
<img src="https://img.shields.io/badge/Protobuf-binary%20protocol-blue" alt="Protobuf">
<img src="https://img.shields.io/badge/WebRTC-audio%2Fvideo-333333?logo=webrtc&logoColor=white" alt="WebRTC">
<img src="https://img.shields.io/badge/GetX-state%20management-8A2BE2" alt="GetX">
<img src="https://img.shields.io/badge/FastAPI-AI%20service-009688?logo=fastapi&logoColor=white" alt="FastAPI">
</p>

> About the name: the project was originally called XZLL-IM and is now **OkIM**. Subdirectories keep the `xzll-im-*` naming, and in-code components (`OkColors` / `OkRadius` / `OkSheet`…) follow the Ok prefix.

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM: one command boots a full production-grade IM system; the chat mock shows the verified end-to-end flow (register, login, friends, messages) with read receipts">
</p>

## ✨ What it does

- **1:1 & group chat**: read receipts (per-message for 1:1, watermark-based for groups), message roaming, offline sync, forwarding & merged forwarding, @mentions
- **Moments**: WeChat-grade rebuild — 3×3 photo grid posting, time formatting, likes wall, threaded comments, sticky comment bar
- **Audio/video calls**: WebRTC signaling + robustness hardening (reconnect after network loss, call conflicts, call quality)
- **Discover**: nearby people (location reporting + distance filter), greetings (accept/reject), topics, QR scan
- **AI assistant**: conversation summaries, task execution traces, RAG knowledge base — with an eval dataset and an independent-review-driven iteration loop
- **Admin console**: full user/group/content governance workflows
- **Stress-testing suite**: Gatling simulations + a Go stress platform (scenario orchestration, live dashboard, ledger archive); mixed scenario of 100k online + 15K concurrent 1:1 chats
- **Security hardening**: service-to-service internal keys (fail-closed filter), IDOR fixes, secrets via environment variables only
- **CI/CD**: GitLab pipeline with push-to-deploy (validate → test → build → deploy, full chain in ~10 minutes)

## 🚀 Quick start

> The one-command installer has been fully verified on a real Linux host (register → login → friends → real-device message, persisted and pushed ✓).

### Requirements

| Item | Requirement |
|---|---|
| OS | Linux x86_64 (verified on CentOS 7 + Docker 26) |
| Docker | 20.10+ with Compose v2 plugin |
| Build tools | JDK 21 + Maven 3.8+ (for the first image build) |
| Resources | RAM ≥8G (a 4G swap is created automatically below that), disk ≥20G |
| Ports | Only **8090** is published; the other 21 services stay internal |

### One-command deploy (Docker mode, default)

```bash
git clone --branch v2 https://github.com/598572/OkIM.git && cd OkIM
sudo ./deploy/install.sh
```

The script does everything without manual steps:

1. Generates `deploy/.env` (three service-to-service keys randomized, chmod 600)
2. Maven packaging + builds 8 service images (7 Java + 1 AI)
3. Starts the full 22-container stack: 9 middleware + 8 apps + 4 one-shot initializers + nginx entry
4. Auto-initializes data: imports 9 Nacos config seeds, creates 9 MQ topics, Mongo indexes, MinIO bucket
5. Registers systemd (`okim.service`) and waits for the entry port

> ⏱️ First run takes ~10–25 min (base image pulls + Maven deps); incremental rebuilds take 3–5 min.

### After deployment

```bash
systemctl start okim              # start the whole stack
systemctl stop okim               # stop it
docker logs -f okim-business      # follow one service
docker compose -p okim ls         # project status
```

- **Entry**: `http://<host-ip>:8090` (HTTP and WebSocket on the same port via nginx)
- **Health probe** (`"code":1` means the chain is healthy):

```bash
curl -X POST http://127.0.0.1:8090/im-auth/verify/code/send \
     -H 'Content-Type: application/json' -d '{"phone":"13800000000"}'
```

- **Logs**: `deploy/logs/<service>/`, or `docker logs okim-<service>`

### No Docker? native mode

```bash
sudo ./deploy/install.sh --mode native
```

Infrastructure still runs containerized (ports bound to 127.0.0.1 only); the 7 Java services run bare under `okim-*.service` units — `systemctl start okim.target` brings them all up.

### Wiring the AI assistant to a real model

The default `fake` offline model works out of the box. To use a real LLM, edit `deploy/.env`:

```bash
AI_CHAT_PROVIDER=openai_compat
AI_CHAT_BASE_URL=https://api.your-llm.com/v1
AI_CHAT_API_KEY=sk-xxxx
AI_CHAT_MODEL=your-model-name
```

Then recreate the AI container: `docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml up -d --force-recreate okim-ai`

### Troubleshooting

| Symptom | Fix |
|---|---|
| minio image pull returns 401 (quay.io now requires login) | Build a local image with `deploy/tools/Dockerfile.minio-native`, then set `OKIM_MINIO_IMAGE=okim-minio:latest` in `.env` |
| Machine freezes during build | RAM <8G — the script auto-creates swap; on very old boxes add swap manually first |
| Phone cannot reach the server | Allow port 8090 in the firewall; router AP isolation blocks phone→server traffic |
| Port 8090 occupied | Change `OKIM_HTTP_PORT` in `.env`, then `up -d okim-nginx` again |

### Client & uninstall

- **Client**: build with Flutter (`cd xzll-im-flutter-client && flutter build apk`); the server address is configured in `lib/constant/app_config_env.dart` before packaging;
- **Uninstall**: `systemctl disable --now okim && docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml down -v` (`-v` also deletes data volumes — careful).

## 🏆 Technical highlights

> The "deceptiveness" of IM is that it looks like everyone could write one. The gap between a demo and a production-grade system may be bigger than the gap between Java and JavaScript. This table cost two years of battle scars.

**Message reliability**

| Problem | Why it's hard | Solution |
|---|---|---|
| No message loss | Network jitter, server restarts, client crashes — any hop can drop a message | Redis ZSet delayed retry queue + RocketMQ persistence fallback; progressive retries 5s→30s→300s, overflow to offline storage |
| No duplicates | Retries, retransmits, and reconnects all create copies | Dual-ID design: `clientMsgId` (UUID) for client-side dedup + `msgId` (snowflake) for server-side ordering |
| Read-receipt storm | Per-message ACKs saturate bandwidth | Watermark mechanism: send a single `lastReadMsgId`, server batch-marks everything below it |

**Connection & presence**

| Problem | Why it's hard | Solution |
|---|---|---|
| Reconnection | Mobile networks flip between Wi-Fi and 4G; reconnects must not lose messages | Exponential-backoff auto-reconnect (1s→30s) + `_pendingSends` queue flushed automatically after reconnect |
| Presence drift | User is on node A while node B still believes they're online | Netty IdleStateHandler heartbeats + scheduled stale-channel cleanup |

**Protocol & delivery**

| Problem | Why it's hard | Solution |
|---|---|---|
| Protocol overhead | JSON is bulky and slow to parse — a bottleneck at high frequency | Protobuf envelope pattern + field-level optimization: `fixed64` for snowflake IDs, `bytes` for UUIDs, chatId computed on the fly and never transmitted |
| Cross-node delivery | Sender and receiver sit on different connection nodes | Three-tier routing: local push → gRPC cross-node forward → offline push-pull (lightweight notify + pull on open) |
| Group broadcast | One message must reach 500 group members | RocketMQ broadcast consumption; each im-connect pushes only to its locally-connected members; read-diffusion stores a single copy |

## 📂 Repository structure

| Directory | Description | Main tech |
|---|---|---|
| `xzll-im-server` | Server: gateway / auth / business / connection / social / console + stress-test modules | Java 17, Spring Boot 3, Spring Cloud, Netty, RocketMQ, MySQL, MongoDB, Redis, Nacos |
| `xzll-im-flutter-sdk` | Flutter IM SDK (protocol, connection management, local storage, read receipts) | Dart, protobuf, sqflite |
| `xzll-im-flutter-client` | Flutter client app (chat, moments, calls, AI assistant) | Flutter 3, GetX |
| `xzll-im-console-web` | Admin console frontend | Vue 3, Vite |
| `xzll-im-ai-service` | AI service (assistant task queue, RAG, model access) | Python, FastAPI, MongoDB |

## 🏛️ Architecture

```mermaid
flowchart LR
    subgraph Clients
        A[Flutter App]
        B[Console Web]
    end
    A -->|HTTPS / WebSocket| G[im-gateway<br/>Gateway + RBAC]
    B --> G
    G --> AUTH[im-auth<br/>Auth]
    G --> BIZ[im-business<br/>Business Logic]
    G --> SOC[im-social<br/>Social / Moments]
    G --> CON[im-console<br/>Admin API]
    BIZ <-->|RocketMQ| CONN[im-connect<br/>Realtime Push]
    BIZ --> DB[(MySQL / MongoDB / Redis)]
    SOC --> DB
    BIZ -.->|Internal key| AI[im-ai-service<br/>AI Assistant]
    AI --> AIDB[(AI MongoDB)]
```


## 🗺️ Roadmap

- [x] monorepo consolidation + six-language README
- [x] one-command `deploy/install.sh` (Docker / systemd dual mode)
- [x] full-chain verification on a Linux host (register / login / friends / real-device message ✓)
- [ ] device screenshots & demo GIFs
- [ ] uniapp SDK
- [ ] full English documentation

## 📜 History

Started in May 2024 and hand-coded for a year and a half; 2025 went quiet in a "it's done — now what?" phase; in early 2026 the project fully embraced AI collaboration and, alongside writing the book, was rebuilt into microservices + an AI assistant; in October 2026 the manuscript was completed, providing the book companion source code as OkIM. **Full story: [STORY.md](./STORY.md)** (Chinese).

## 🤝 Contributing

Issues and PRs are welcome. Please make sure `flutter analyze` / `mvn test` pass before submitting; for architecture or protocol changes, open an issue first.

## ⭐ Star history

[![Star History Chart](https://api.star-history.com/svg?repos=598572/OkIM&type=Date)](https://star-history.com/#598572/OkIM&Date)

## 📮 Community & resources

- 💬 **WeChat official account**: 蝎子莱莱爱打怪
- 📝 **Long-form articles**: [Juejin profile](https://juejin.cn/user/1239904847403927/posts) (IM deep-dives + AI collaboration practices, in Chinese)
- 📖 **Companion book** (Tsinghua University Press, Chinese): 13 chapters covering protocol design, 1:1 & group chat, audio/video, security audit, stress testing, and the AI assistant

## 📄 License

This project uses the OkIM Community Learning License: free for non-commercial learning, teaching, research and experiments. Commercial use of the covered material requires prior written authorization. See LICENSE for the terms and NOTICE.md for third-party materials. Contact: WeChat h15230853779.
