<p align="center">
<a href="./README.md">简体中文</a> · <a href="./README_EN.md">English</a> · 日本語 · <a href="./README_AR.md">العربية</a> · <a href="./README_ES.md">Español</a> · <a href="./README_RU.md">Русский</a>
</p>

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM：15万常時接続・2.2万件/秒の単一チャット負荷試験と29件のAIセキュリティ修正を完了した本番志向の分散IM・LangGraph/RAG AIアシスタント">
</p>

<p align="center">
  <a href="https://github.com/598572/OkIM/tree/v2"><img src="https://img.shields.io/badge/書籍対応タグ-v2-0F766E?style=flat-square" alt="書籍対応タグ v2"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/ライセンス-コミュニティ学習版-334155?style=flat-square" alt="コミュニティ学習版ライセンス"></a>
  <img src="https://img.shields.io/badge/Backend-Java%2021%20%7C%20Netty%20%7C%20gRPC-0D9488?style=flat-square" alt="Java 21 Netty gRPC">
  <img src="https://img.shields.io/badge/AI-FastAPI%20%7C%20LangGraph%20%7C%20Qdrant-2563EB?style=flat-square" alt="FastAPI LangGraph Qdrant">
  <img src="https://img.shields.io/badge/Clients-Flutter%20%7C%20Vue%203-475569?style=flat-square" alt="Flutter and Vue 3">
</p>

<p align="center">
  <a href="#showcase">画面紹介</a> ·
  <a href="#benchmarks">負荷検証とセキュリティ</a> ·
  <a href="#architecture">システム構成</a> ·
  <a href="#book">関連書籍</a> ·
  <a href="#quickstart">クイックスタート</a> ·
  <a href="#source-map">ソース構成</a> ·
  <a href="https://gitee.com/xzll-gitee/OkIM">Gitee ミラー</a>
</p>

---

**OkIM は本番レベルのエンジニアリング基準で継続的に進化させているフルスタック分散インスタントメッセージング（IM）＋ AI アプリケーション基盤です。** 高並行な 1 対 1・グループチャット、モーメンツ（SNS フィード）、WebRTC 音声/ビデオ通話、そして **LangGraph + Qdrant RAG による AI メッセージアシスタント**を単一のプロダクトに統合し、Java 21 マイクロサービス、自作 Flutter IM SDK / アプリ、Vue 3 管理画面、Python AI サービスで構成しています。

本リポジトリは清華大学出版社より刊行予定の専門書 **《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》**（2026 年 12 月末出版予定）の完全付属ソースコードです。既存の V1 コードベースを起点に、AI 協業による調査・仕様駆動開発・クロスプラットフォーム実装・17 ラウンドの負荷試験・マルチロール AI セキュリティ監査・CI/CD 継続デプロイを経て `v2` へ進化させました。

---

<a id="showcase"></a>
## プロダクト画面紹介

<p align="center">
  <img src="./assets/readme/showcase.webp" width="100%" alt="OkIM の実動作画面：未読数・@メンション付き会話一覧、モーメンツ投稿とコメント、Vue 3 管理コンソール">
</p>

> 2026 年 9 月の実機テスト画面です（テストアカウント・テストデータを使用。管理画面のユーザー総数は負荷試験データ規模です）。

| 領域 | 実装済み機能 |
| :--- | :--- |
| **メッセージ・関係管理** | 1 対 1 / グループチャット、フレンド申請、取消・転送、複数端末の既読同期、オフライン同期、未読バッジ・`@メンション` 通知 |
| **ソーシャル・通話** | 9 枚画像モーメンツ、いいね・スレッドコメント、トピック、近くの人、WebRTC / LiveKit 音声・ビデオ通話シグナリング |
| **AI メッセージアシスタント** | 会話の区間要約、元メッセージ引用付きの履歴 Q&A、人間確認を必須とする ToDo 抽出ワークフロー |
| **管理・ガバナンス** | 統計ダッシュボード、ユーザー/グループ/メッセージ管理、NG ワード検知、通報処理、利用停止、AI タスク管理 |

---

<a id="benchmarks"></a>
## 実測ベンチマーク・AI アシスタント・セキュリティ改修

### 1. 固定環境ベースラインでの負荷試験結果

> 測定環境：ESXi 単一インスタンス固定ベースライン（`im-connect`・`im-business` 各 1 インスタンス、RocketMQ 単一 Broker、Go 製負荷試験ツール 2 台発圧、本文 256 バイト）。数値はこの測定条件に限定されます。

| シナリオ | 実測指標 | 安定性・整合性 |
| :--- | :--- | :--- |
| **1 対 1 高スループット（5 分定常）** | 上り **2.2 万通/秒** · Ack P99 `255 / 231 ms` · 到達 P99 `274 / 253 ms` | メッセージ欠損ゼロ、DB 永続化 1:1 |
| **常時接続キャパシティ** | **15 万**同時接続を維持 | 異常切断 `0` |
| **50% 再接続ストーム** | 5 万接続の一斉切断から **40.2 秒**で全回復 | 連鎖障害なし |
| **30 分耐久試験** | 10K msg/s を 30 分継続（累計 **1,830 万通**） | `Missing = 0`、DB 永続化 1:1 |
| **複合高負荷** | 15 万接続 + 15K/s 1 対 1（到達 P99 `228 ms`）；15 万接続 + 約 5 万/s グループ配信（到達 P99 `495 ms`） | 異常切断ゼロ、永続化 1:1 |

### 2. 本番境界を意識した RAG・AI メッセージアシスタント

- **Java / Python の責務分離**：認証・会話/グループ権限チェックと業務状態管理は Java 側で厳密に制御し、Python（FastAPI）はモデル呼び出し・検索・非同期オーケストレーションに専念。
- **ハイブリッド検索とリランキング**：**LangGraph** で多段ワークフローを組み、**Qdrant** による**ベクトル検索＋キーワード検索の 2 系統リコールと RRF 統合リランキング**を実装。回答には必ず元メッセージ引用を付与し、ToDo 登録は人間確認後に実行。
- **定量評価**：オフライン評価セットにより、品質・レイテンシ・コストの 3 軸で 4 種類の検索方式を比較検証。

### 3. マルチロール AI セキュリティ監査と修復クローズ

- OpenCode のマルチロール監査ワークフロー（`lead`・`fix-engineer`・`dynamic-tester` 等）を用い、6 ラウンドの検証を経て認証・権限昇格/IDOR・なりすまし送信・設定不備など **29 件のセキュリティ課題**を修正し、プローブ再送で再検証を完了。

> **詳細な実践プロセスを知りたい方へ**：**17 ラウンドの負荷試験チューニング、29 件の脆弱性検証と修正、LangGraph/RAG 比較評価、および AI 全工程開発の方法論と思考**は、すべて関連書籍 [《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》](#book) に体系的にまとめています。

---

<a id="architecture"></a>
## システム構成と注目ソースコード

<p align="center">
  <img src="./assets/readme/architecture.webp" width="100%" alt="OkIM フルスタックシステム構成図：Flutter/Vue/Go 負荷試験から Nginx、im-gateway、Netty im-connect、Java 21 マイクロサービス、RocketMQ、各種DB、Python FastAPI LangGraph + Qdrant RAG エンジンまでの全体像">
</p>

| エンジニアリング課題 | OkIM での実装アプローチ | ソース入口 |
| :--- | :--- | :--- |
| **欠損・重複防止と既読管理** | `clientMsgId` と `msgId` の二重 ID、ACK/リトライ、Redis Lua 原子重複排除、既読ウォーターマーク | [Protobuf 定義](./xzll-im-server/im-common/src/main/proto/message_service.proto) · [SDK コア](./xzll-im-flutter-sdk/lib/src/core/xzll_im_client.dart) |
| **不安定回線・切断復帰** | 自作 Flutter SDK が接続状態遷移・SQLite ローカルDB・送信待ちキューを管理し再接続後に自動再送 | [Flutter SDK](./xzll-im-flutter-sdk/lib/src/) |
| **ノード間ルーティングとピーク平準化** | Nginx コンシステントハッシュ + Netty 常時接続、gRPC ノード間転送、RocketMQ 非同期配信 | [接続サービス](./xzll-im-server/im-connect/) · [業務サービス](./xzll-im-server/im-business/) |
| **業務への安全な AI 組み込み** | Java でアクセス権限を再検証し、Python/FastAPI + LangGraph + Qdrant で検索・要約・評価を実行 | [AI フロー](./xzll-im-ai-service/app/flows/) · [AI サービス説明](./xzll-im-ai-service/README.md) |
| **性能検証とワンコマンド構築** | Shell + Docker Compose で 7 つの Java サービス・AI・ミドルウェアを一括起動；Go ツールで負荷測定 | [デプロイ](./deploy/) · [Go 負荷試験](./xzll-im-server/im-stress-test/) |

---

<a id="book"></a>
## 関連書籍：《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》

**《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》**  
清華大学出版社 · 全 **13 章＋付録 A（29.6 万字）** · **2026 年 12 月末出版予定**

| 章構成 | 主な内容（本リポジトリの実戦に基づく） |
| :--- | :--- |
| **第 1〜4 章｜現状把握と証跡分析** | AI 開発 6 原則、Skill/Hook/MCP/Subagent/Workflow 設計、コードマップ生成、読み取り専用解析 Skill と実機証跡診断 |
| **第 5〜7 章｜仕様駆動とクロスプラットフォーム開発** | OpenSpec による仕様駆動開発（SDD）、グループ権限・既読、WebRTC/LiveKit 通話実装、Flutter アプリと Vue 管理画面の継続改善 |
| **第 8〜10 章｜負荷試験・セキュリティ・CI/CD** | **17 ラウンドの負荷試験とボトルネック解消**、**マルチロール AI セキュリティ監査（29 件修正）**、GitLab CI/CD 無停止リリース検証 |
| **第 11〜13 章｜AI アプリ実装と設計思考** | LLM/RAG/MCP/Agent 基礎、**LangGraph + Qdrant ハイブリッド RAG アシスタント実装と評価**、生産性計測とエンジニアの思考法 |

> 書籍付属の無料資料リポジトリ（解析 Skill・証跡 MCP・負荷/セキュリティ検証スクリプト・章別スナップショット索引）は出版に合わせて公開予定です。

---

<a id="quickstart"></a>
## クイックスタート

### 1. 書籍対応バージョン `v2` をクローン

```bash
git clone --branch v2 https://github.com/598572/OkIM.git
cd OkIM
```

Gitee ミラー：`git clone --branch v2 https://gitee.com/xzll-gitee/OkIM.git`

### 2. サーバー環境を一括構築（Linux x86_64）

> 前提条件：Docker 20.10+（Compose v2）、**JDK 21・Maven 3.8+**、Git、OpenSSL、メモリ 8 GB 以上・空き容量 20 GB 以上、**8090** ポート疎通。

```bash
sudo ./deploy/install.sh --mode docker
```

`deploy/.env` と内部サービス鍵を自動生成し、7 つの Java サービス・Python AI・ミドルウェア・Nginx 入口を構築起動します（設定例：[`deploy/env.example`](./deploy/env.example)）。

### 3. 動作確認と Flutter アプリのビルド

```bash
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml ps
sudo docker logs -f okim-business

curl -X POST http://127.0.0.1:8090/im-auth/verify/code/send \
  -H 'Content-Type: application/json' \
  -d '{"phone":"13800000000"}'
```

Android APK のビルド（Dart SDK `>=3.9.0 <4.0.0`）：

```bash
cd xzll-im-flutter-client
flutter pub get
flutter build apk --dart-define=ENVIRONMENT=dev \
  --dart-define=HOST=192.168.1.100 \
  --dart-define=HTTP_PORT=8090 --dart-define=WS_PORT=8090
```

詳細は[クライアント環境設定](./xzll-im-flutter-client/lib/constant/app_config_env.dart)および Vue 3 管理画面 [`xzll-im-console-web/`](./xzll-im-console-web/) を参照してください。

<details>
<summary><strong>AI アシスタント：実モデルの接続設定</strong></summary>

デフォルトの `fake` プロバイダーでオフライン検証が可能です。実モデルを使う場合は `deploy/.env` を設定し `okim-ai` を再作成します：

```dotenv
AI_CHAT_PROVIDER=openai_compat
AI_CHAT_BASE_URL=https://api.your-llm.com/v1
AI_CHAT_API_KEY=your-api-key
AI_CHAT_MODEL=your-model-name
```

```bash
sudo docker compose -p okim --env-file deploy/.env \
  -f deploy/docker-compose.okim.yml up -d --force-recreate okim-ai
```

埋め込みモデルは [`xzll-im-ai-service/.env.example`](./xzll-im-ai-service/.env.example) を参照してください。

</details>

<details>
<summary><strong>運用管理・native モード・トラブルシュート</strong></summary>

```bash
sudo systemctl start okim
sudo systemctl stop okim
# Java サービスを systemd 個別管理する場合
sudo ./deploy/install.sh --mode native
# データを保持したまま停止（down -v はボリューム削除）
sudo systemctl disable --now okim
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml down
```

</details>

---

<a id="source-map"></a>
## ソースナビゲーション

| モジュール | 役割 | 主な技術 |
| :--- | :--- | :--- |
| [`xzll-im-server`](./xzll-im-server/) | ゲートウェイ・認証・接続・業務・SNS・管理・同期・Go 負荷試験 | Java 21, Spring Boot 3 / Cloud, Netty, gRPC, RocketMQ, MySQL, MongoDB, Redis |
| [`xzll-im-flutter-sdk`](./xzll-im-flutter-sdk/) | プロトコル・接続管理・SQLite 保存・再接続・既読制御 | Dart, Protobuf, SQLite |
| [`xzll-im-flutter-client`](./xzll-im-flutter-client/) | チャット・モーメンツ・通話・AI アシスタント画面 | Flutter, GetX |
| [`xzll-im-console-web`](./xzll-im-console-web/) | Web 管理コンソール | Vue 3, Vite, Element Plus |
| [`xzll-im-ai-service`](./xzll-im-ai-service/) | モデル呼び出し・ハイブリッド検索・オーケストレーション・評価 | Python, FastAPI, LangGraph, Qdrant, MongoDB |

> 旧名称 `xzll-im` の名残でサブディレクトリは `xzll-im-*` となっています。開発ストーリーは [STORY.md](./STORY.md) をご覧ください。

---

## コミュニティ・コントリビュート・ライセンス

- **技術コラム & IM 議論**：知識星球 [**「蝎子莱莱爱打怪·AI与IM学习」**](https://t.zsxq.com/Vvopc) にて **分散 IM アーキテクチャ連載**・AI エンジニアリング実践・**IM 設計/ソースコード質問トピック**を継続発信中。公開記事は WeChat 公式アカウント「蝎子莱莱爱打怪」・[稀土掘金](https://juejin.cn/user/1239904847403927/posts) でも配信しています。作者 WeChat：`h15230853779`（追加いただければ技術交流グループへもご招待します）。
- **関連オープンソース**：AI 開発・Agent 実践ガイド [xzll-allin-ai](https://github.com/598572/xzll-allin-ai)（12 テーマ・150 本以上）。
- **コントリビュート**：[Issue](https://github.com/598572/OkIM/issues) / [PR](https://github.com/598572/OkIM/pulls) 歓迎（再現手順・ログ・検証結果を添えてください）。
- **ライセンス**：[OkIM コミュニティ学習版ライセンス](./LICENSE)（非商用学習・教育・研究は無料、商用利用は書面許諾が必要）。サードパーティ表記は [NOTICE.md](./NOTICE.md) を参照。

<details>
<summary>WeChat で QR を読み取り知識星球「蝎子莱莱爱打怪·AI与IM学习」へ参加</summary>
<br />
<p align="left">
  <a href="https://t.zsxq.com/Vvopc">
    <img src="./assets/readme/zsxq-qr.jpg" width="180" alt="知識星球 QR コード：蝎子莱莱爱打怪·AI与IM学习">
  </a>
</p>
</details>
