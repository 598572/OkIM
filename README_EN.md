<p align="center">
<a href="./README.md">简体中文</a> · English · <a href="./README_JA.md">日本語</a> · <a href="./README_AR.md">العربية</a> · <a href="./README_ES.md">Español</a> · <a href="./README_RU.md">Русский</a>
</p>

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM: Production-grade full-stack distributed IM and LangGraph/RAG AI assistant with 150K persistent connections, 22K msg/s 1:1 throughput, and 29 security findings closed">
</p>

<p align="center">
  <a href="https://github.com/598572/OkIM/tree/v2"><img src="https://img.shields.io/badge/Book%20Tag-v2-0F766E?style=flat-square" alt="Book Companion Tag v2"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-Community%20Learning-334155?style=flat-square" alt="Community Learning License"></a>
  <img src="https://img.shields.io/badge/Backend-Java%2021%20%7C%20Netty%20%7C%20gRPC-0D9488?style=flat-square" alt="Java 21 Netty gRPC">
  <img src="https://img.shields.io/badge/AI-FastAPI%20%7C%20LangGraph%20%7C%20Qdrant-2563EB?style=flat-square" alt="FastAPI LangGraph Qdrant">
  <img src="https://img.shields.io/badge/Clients-Flutter%20%7C%20Vue%203-475569?style=flat-square" alt="Flutter and Vue 3">
</p>

<p align="center">
  <a href="#showcase">UI Showcase</a> ·
  <a href="#benchmarks">Benchmarks &amp; Security</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#book">Companion Book</a> ·
  <a href="#quickstart">Quick Start</a> ·
  <a href="#source-map">Source Map</a> ·
  <a href="https://gitee.com/xzll-gitee/OkIM">Gitee Mirror</a>
</p>

---

**OkIM is a continuously evolved, production-grade full-stack distributed Instant Messaging (IM) and AI engineering project.** It unifies high-concurrency 1:1 & group chat, Moments social feeds, WebRTC audio/video calling, and a **LangGraph + Qdrant RAG AI Message Assistant** into one real codebase spanning Java 21 microservices, a custom Flutter IM SDK & mobile app, a Vue 3 admin console, and a Python AI service.

This repository is the complete companion source code for the Tsinghua University Press technical book ***《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》*** (*Mastering Existing Codebases: End-to-End AI Engineering with Claude Code & OpenCode*, expected late December 2026). Starting from an existing V1 codebase, the project walks through AI-assisted discovery, spec-driven development, cross-platform delivery, 17 rounds of load-test tuning, multi-role AI security auditing, and continuous CI/CD deployment to reach the open-sourced `v2`.

---

<a id="showcase"></a>
## Product UI Showcase

<p align="center">
  <img src="./assets/readme/showcase.webp" width="100%" alt="OkIM real product interfaces: recent conversations with unread badges and @mentions, Moments feed with comments, and Vue 3 admin console">
</p>

> Captured from real test runs in September 2026 using test accounts and synthetic data (dashboard totals reflect load-test data scale).

| Domain | Implemented Capabilities |
| :--- | :--- |
| **Messaging & Relationships** | 1:1 & group chat, friend requests, recall, forwarding, multi-device read receipts, offline message sync, unread counters & `@mention` highlights |
| **Social & Audio/Video** | 9-grid Moments feed, likes & threaded comments, topics, nearby discovery, WebRTC / LiveKit 1:1 & group call signaling |
| **AI Message Assistant** | Segmented conversation summaries, citation-backed historical Q&A, action-item extraction with mandatory human confirmation |
| **Admin & Governance** | Analytics dashboard, user/group/message moderation, sensitive-word inspection, abuse reports, bans, and AI task governance |

---

<a id="benchmarks"></a>
## Verified Benchmarks, AI Assistant & Security Closure

### 1. Frozen-Baseline Load Test Results

> Test environment: Single-instance ESXi frozen baseline (1 `im-connect` + 1 `im-business` instance, single RocketMQ broker, dual-host Go load generator, 256-byte message payload). Results apply strictly under these conditions.

| Scenario | Measured Metrics | Stability & Consistency |
| :--- | :--- | :--- |
| **1:1 High Throughput (5-min steady state)** | **22,000 msg/s** uplink · Ack P99 `255 / 231 ms` · Delivery P99 `274 / 253 ms` | Zero missing messages, 1:1 DB persistence |
| **Persistent Connection Capacity** | **150,000** concurrent long-lived connections online | `0` abnormal disconnects |
| **50% Reconnect Storm** | 50,000 dropped connections fully recovered in **40.2 s** | Stable recovery, no cascade failure |
| **30-Minute Endurance Run** | 10K msg/s sustained for 30 min (**18.3M** total messages) | `Missing = 0`, 1:1 DB persistence |
| **Mixed Heavy Workload** | 150K conn + 15K/s 1:1 chat (Delivery P99 `228 ms`); 150K conn + ~50K/s group fan-out (Delivery P99 `495 ms`) | Zero abnormal drops, 1:1 persistence |

### 2. Production-Bounded RAG & AI Message Assistant

- **Strict Java / Python boundary**: Java enforces authentication, conversation/group membership access checks, and business state; Python (FastAPI) handles LLM invocation, retrieval, and workflow execution.
- **Hybrid Retrieval & Reranking**: **LangGraph** orchestrates multi-step summaries and Q&A; **Qdrant** powers **vector + BM25 keyword dual-path retrieval with RRF fusion reranking**, attaching verifiable source message citations and requiring human confirmation before persisting extracted to-dos.
- **Quantitative Evaluation**: Offline evaluation datasets benchmark 4 retrieval strategies across answer quality, end-to-end latency, and token cost.

### 3. Multi-Role AI Security Audit & Remediation

- Using OpenCode multi-role security review workflows (`lead`, `fix-engineer`, `dynamic-tester`), **29 security issues** across authentication, authorization/IDOR, message spoofing, and configuration hardening were discovered across 6 audit/attack rounds, remediated, and re-verified with probe replays.

> **Want the complete engineering walkthrough?** All **17 rounds of load-test diagnostics, 29 security exploit & remediation write-ups, LangGraph/RAG retrieval evaluations, and practical AI engineering methodology** are documented in [《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》](#book).

---

<a id="architecture"></a>
## System Architecture & Code Highlights

<p align="center">
  <img src="./assets/readme/architecture.webp" width="100%" alt="OkIM full-stack production architecture: clients and Go load generator through Nginx to im-gateway and Netty im-connect, Java 21 microservices, RocketMQ, MySQL/MongoDB/Redis/Nacos/MinIO, and Python FastAPI LangGraph + Qdrant hybrid RAG engine">
</p>

| Engineering Problem | How OkIM Solves It | Code Entry |
| :--- | :--- | :--- |
| **Reliable Delivery & Read State** | `clientMsgId` + `msgId` dual-ID design, receipts, retries, Redis Lua atomic deduplication, and read watermarks | [Protobuf Schema](./xzll-im-server/im-common/src/main/proto/message_service.proto) · [SDK Core](./xzll-im-flutter-sdk/lib/src/core/xzll_im_client.dart) |
| **Unstable Network & Reconnect** | Custom Flutter SDK manages connection lifecycle, local SQLite message store, and pending send queue | [Flutter SDK](./xzll-im-flutter-sdk/lib/src/) |
| **Cross-Node Routing & Peak Shaving** | Nginx consistent hashing + Netty long connections, gRPC cross-node forwarding, RocketMQ async fan-out & offline storage | [Connect Service](./xzll-im-server/im-connect/) · [Business Service](./xzll-im-server/im-business/) |
| **Safe AI Integration into Business** | Java verifies conversation permissions; Python/FastAPI + LangGraph + Qdrant executes retrieval, summarization, and evals | [AI Flows](./xzll-im-ai-service/app/flows/) · [AI Service Docs](./xzll-im-ai-service/README.md) |
| **Capacity Verification & One-Click Deploy** | Shell + Docker Compose boots 7 Java services, Python AI, and infra; Go stress tester outputs full reports | [Deploy Scripts](./deploy/) · [Go Stress Tester](./xzll-im-server/im-stress-test/) |

---

<a id="book"></a>
## Companion Book: 《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》

***《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》***  
Tsinghua University Press · **13 Chapters + Appendix A (296,000 Chinese words)** · **Expected late December 2026**

Rather than toy AI demos, this book follows **OkIM's real evolution from V1 to V2** end to end:

| Part | Core Engineering Practices (Grounded in This Repo) |
| :--- | :--- |
| **Ch. 1–4 · Understanding & Forensics** | Six AI engineering principles, Skill/Hook/MCP/Subagent/Workflow orchestration, codebase mapping, read-only analysis skills, and human-operated + AI-evidenced audits |
| **Ch. 5–7 · Spec-Driven Cross-Platform Delivery** | OpenSpec (SDD), group permissions & read receipts, dynamic workflows for WebRTC/LiveKit calling, and iterative Flutter App & Vue Console polish |
| **Ch. 8–10 · Load Testing, Security & CI/CD** | **17-round frozen-baseline load testing & tuning**, **multi-role AI security auditing (29 issues fixed & re-verified)**, and headless GitLab CI/CD rollout under live traffic |
| **Ch. 11–13 · AI Product Integration & Thinking** | LLM/RAG/MCP/Agent engineering foundations, **LangGraph + Qdrant hybrid RAG assistant & evaluation**, plus engineering productivity measurement and reflections |

> The free companion materials repository (analysis skills, evidence MCP, load/security scripts, and chapter snapshot index) will open publicly alongside the book release.

---

<a id="quickstart"></a>
## Quick Start

### 1. Clone the Book Companion Tag (`v2`)

`v2` pins the completed V1 → V2 state covered in the book; `main` continues ongoing development:

```bash
git clone --branch v2 https://github.com/598572/OkIM.git
cd OkIM
```

Gitee mirror (China): `git clone --branch v2 https://gitee.com/xzll-gitee/OkIM.git`

### 2. Boot the Backend Stack (Linux x86_64)

> Prerequisites: Docker 20.10+ (Compose v2), **JDK 21, Maven 3.8+**, Git, OpenSSL, 8 GB+ RAM, 20 GB+ disk, and port **8090** reachable.

```bash
sudo ./deploy/install.sh --mode docker
```

The installer generates `deploy/.env` and randomized internal service keys, builds 7 Java services and the Python AI container, and boots middleware plus the Nginx gateway (`okim.service` registered if systemd is available). See [`deploy/env.example`](./deploy/env.example).

### 3. Verify Services & Build the Flutter Client

```bash
# Check container status and business logs
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml ps
sudo docker logs -f okim-business

# Verify unified HTTP/WS entrypoint on port 8090
curl -X POST http://127.0.0.1:8090/im-auth/verify/code/send \
  -H 'Content-Type: application/json' \
  -d '{"phone":"13800000000"}'
```

Build the Android app (Dart SDK `>=3.9.0 <4.0.0`):

```bash
cd xzll-im-flutter-client
flutter pub get
# Replace 192.168.1.100 with your reachable server IP
flutter build apk --dart-define=ENVIRONMENT=dev \
  --dart-define=HOST=192.168.1.100 \
  --dart-define=HTTP_PORT=8090 --dart-define=WS_PORT=8090
```

See [Client Environment Config](./xzll-im-flutter-client/lib/constant/app_config_env.dart) and Vue 3 admin console in [`xzll-im-console-web/`](./xzll-im-console-web/) ([`vite.config.ts`](./xzll-im-console-web/vite.config.ts)).

<details>
<summary><strong>AI Assistant: Connect a Real LLM & Embeddings</strong></summary>

The default `fake` provider enables offline protocol debugging. To enable real summaries, RAG Q&A, and to-do extraction, configure an OpenAI-compatible provider in `deploy/.env`:

```dotenv
AI_CHAT_PROVIDER=openai_compat
AI_CHAT_BASE_URL=https://api.your-llm.com/v1
AI_CHAT_API_KEY=your-api-key
AI_CHAT_MODEL=your-model-name
```

Recreate the AI container:

```bash
sudo docker compose -p okim --env-file deploy/.env \
  -f deploy/docker-compose.okim.yml up -d --force-recreate okim-ai
```

Configure embeddings via [`xzll-im-ai-service/.env.example`](./xzll-im-ai-service/.env.example). See [AI Service Docs](./xzll-im-ai-service/README.md).

</details>

<details>
<summary><strong>Operations, Native Mode & Troubleshooting</strong></summary>

Manage via systemd (Docker mode):

```bash
sudo systemctl start okim
sudo systemctl stop okim
```

Run Java services directly as systemd units (`native` mode):

```bash
sudo ./deploy/install.sh --mode native
```

| Symptom | Where to Check |
| :--- | :--- |
| Image pull failure | Check registry access; alternative MinIO Dockerfiles are in [`deploy/tools/`](./deploy/tools/) |
| Build OOM | Verify free RAM and swap before building |
| Phone cannot connect | Check server IP, port 8090, firewall, LAN subnet, and router AP isolation |
| Port 8090 conflict | Update `OKIM_HTTP_PORT` in `deploy/.env` and matching client build flags |

Stop containers while keeping data volumes (`down -v` deletes data):

```bash
sudo systemctl disable --now okim
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml down
```

</details>

---

<a id="source-map"></a>
## Source Map

| Module | Responsibilities | Stack |
| :--- | :--- | :--- |
| [`xzll-im-server`](./xzll-im-server/) | Gateway, auth, connect, business, social, console, sync & Go stress tester | Java 21, Spring Boot 3 / Cloud, Netty, gRPC, RocketMQ, MySQL, MongoDB, Redis |
| [`xzll-im-flutter-sdk`](./xzll-im-flutter-sdk/) | Binary protocol, connection lifecycle, local SQLite store, reconnect & acks | Dart, Protobuf, SQLite |
| [`xzll-im-flutter-client`](./xzll-im-flutter-client/) | 1:1/group chat, Moments, calling & AI assistant UI | Flutter, GetX |
| [`xzll-im-console-web`](./xzll-im-console-web/) | Dashboard & moderation console | Vue 3, Vite, Element Plus |
| [`xzll-im-ai-service`](./xzll-im-ai-service/) | LLM calls, hybrid retrieval, workflow orchestration, callbacks & evals | Python, FastAPI, LangGraph, Qdrant, MongoDB |

> Originally named `xzll-im`, subdirectories keep the `xzll-im-*` convention. Read the full backstory in [STORY.md](./STORY.md).

---

## Community, Contributing & License

- **Technical Columns & IM Discussions**: Knowledge Planet [**「蝎子莱莱爱打怪·AI与IM学习」**](https://t.zsxq.com/Vvopc) — ongoing **Distributed IM Architecture Series**, AI engineering write-ups, and dedicated **IM architecture & source-code Q&A topics**. Public posts are also published on WeChat Official Account (`蝎子莱莱爱打怪`) and [Juejin](https://juejin.cn/user/1239904847403927/posts). Author WeChat: `h15230853779` (add me to join the technical discussion group as well).
- **Companion Open-Source Guide**: [xzll-allin-ai](https://github.com/598572/xzll-allin-ai) — AI coding tools & Agent engineering guide (12 topics, 150+ verified docs).
- **Contributing**: [Issues](https://github.com/598572/OkIM/issues) and [PRs](https://github.com/598572/OkIM/pulls) are welcome with reproduction steps, logs, and verification notes; please open an issue first for protocol or architectural changes.
- **License**: Released under the [OkIM Community Learning License](./LICENSE) — free for non-commercial learning, teaching, research, and experimentation; commercial use requires prior written authorization from the author. Third-party notices are in [NOTICE.md](./NOTICE.md).

<details>
<summary>Scan via WeChat to join Knowledge Planet「蝎子莱莱爱打怪·AI与IM学习」(IM Discussions &amp; Q&amp;A)</summary>
<br />
<p align="left">
  <a href="https://t.zsxq.com/Vvopc">
    <img src="./assets/readme/zsxq-qr.jpg" width="180" alt="Knowledge Planet QR Code: 蝎子莱莱爱打怪·AI与IM学习">
  </a>
</p>
</details>
