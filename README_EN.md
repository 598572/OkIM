[简体中文](./README.md) | English | [日本語](./README_JA.md) | [العربية](./README_AR.md) | [Español](./README_ES.md) | [Русский](./README_RU.md)

# OkIM

> A production-grade instant messaging system built from scratch: Spring Cloud microservices + full-stack Flutter (SDK / app / admin console) + AI assistant.
> This repository contains the companion code for all 12 chapters of the book of the same name (Tsinghua University Press, in progress).

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](./LICENSE)
![Java](https://img.shields.io/badge/Java-17-orange)
![Spring Boot](https://img.shields.io/badge/Spring%20Boot-3.x-brightgreen)
![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B)

> About the name: the project was originally called XZLL-IM and is now **OkIM**. Subdirectories keep the `xzll-im-*` naming, and in-code components (`OkColors` / `OkRadius` / `OkSheet`…) follow the Ok prefix.

## What it does

- **1:1 & group chat**: read receipts (per-message for 1:1, watermark-based for groups), message roaming, offline sync, forwarding & merged forwarding, @mentions
- **Moments**: WeChat-grade rebuild — 3×3 photo grid posting, time formatting, likes wall, threaded comments, sticky comment bar
- **Audio/video calls**: WebRTC signaling + robustness hardening (reconnect after network loss, call conflicts, call quality)
- **Discover**: nearby people (location reporting + distance filter), greetings (accept/reject), topics, QR scan
- **AI assistant**: conversation summaries, task execution traces, RAG knowledge base — with an eval dataset and an independent-review-driven iteration loop
- **Admin console**: full user/group/content governance workflows
- **Stress-testing suite**: Gatling simulations + a Go stress platform (scenario orchestration, live dashboard, ledger archive); mixed scenario of 100k online + 15K concurrent 1:1 chats
- **Security hardening**: service-to-service internal keys (fail-closed filter), IDOR fixes, secrets via environment variables only
- **CI/CD**: GitLab pipeline with push-to-deploy (validate → test → build → deploy, full chain in ~10 minutes)

## Repository structure

| Directory | Description | Main tech |
|---|---|---|
| `xzll-im-server` | Server: gateway / auth / business / connection / social / console + stress-test modules | Java 17, Spring Boot 3, Spring Cloud, Netty, RocketMQ, MySQL, MongoDB, Redis, Nacos |
| `xzll-im-flutter-sdk` | Flutter IM SDK (protocol, connection management, local storage, read receipts) | Dart, protobuf, sqflite |
| `xzll-im-flutter-client` | Flutter client app (chat, moments, calls, AI assistant) | Flutter 3, GetX |
| `xzll-im-console-web` | Admin console frontend | Vue 3, Vite |
| `xzll-im-ai-service` | AI service (assistant task queue, RAG, model access) | Python, FastAPI, MongoDB |

## Architecture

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

## Quick start

> A one-command all-in-one deployment script is in progress; for now, deploy per subdirectory.

```bash
# 1. Server (prepare .env first: Nacos/Redis/Mongo/internal keys — see the compose files)
cd xzll-im-server
docker compose up -d

# 2. AI service
cd xzll-im-ai-service
cp .env.example .env   # fill in model config

# 3. Client
cd xzll-im-flutter-client
flutter run
```

## History

Started in May 2024 and hand-coded for a year and a half; 2025 went quiet in a "it's done — now what?" phase; in early 2026 the project fully embraced AI collaboration and, alongside writing the book, was rebuilt into microservices + an AI assistant; in October 2026 all 12 chapters were completed, honoring the old repo's open-source promise. **Full story: [STORY.md](./STORY.md)** (Chinese).

## Resources

- 📖 **Companion book** (Tsinghua University Press, in progress, Chinese): 12 chapters covering protocol design, 1:1 & group chat, audio/video, security audit, stress testing, and the AI assistant
- 💬 **WeChat official account**: 蝎子莱莱爱打怪

## License

[Apache-2.0](./LICENSE). For commercial licensing, private deployment and technical support, contact via the WeChat official account.
