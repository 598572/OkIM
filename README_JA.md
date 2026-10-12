[简体中文](./README.md) | [English](./README_EN.md) | 日本語 | [العربية](./README_AR.md) | [Español](./README_ES.md) | [Русский](./README_RU.md)

# OkIM

> ゼロから作り上げたプロダクションレベルのインスタントメッセージングシステム：Spring Cloud マイクロサービス + Flutter フルスタック（SDK / アプリ / 管理コンソール）+ AI アシスタント。
> 本リポジトリは、同名書籍（清华大学出版社・執筆中）の全12章に対応するコードです。

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](./LICENSE)
![Java](https://img.shields.io/badge/Java-17-orange)
![Spring Boot](https://img.shields.io/badge/Spring%20Boot-3.x-brightgreen)
![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B)

> 名前について：プロジェクトの旧名は XZLL-IM、現在は **OkIM** です。サブディレクトリは `xzll-im-*` の命名をそのまま使い、コード内コンポーネント（`OkColors` / `OkRadius` / `OkSheet`…）は Ok プレフィックスを採用しています。

## できること

- **1対1 / グループチャット**：既読管理（1対1はメッセージ単位、グループはウォーターマーク方式）、メッセージローミング、オフライン同期、転送/まとめて転送、@メンション
- **モーメンツ（朋友圈）**：WeChat級の作り込み——9分割画像投稿、時刻表示、いいねウォール、スレッド型コメント、スティッキーコメントバー
- **音声/ビデオ通話**：WebRTC シグナリング + 堅牢性対策（切断後の再接続、着信競合、通話品質）
- **発見ページ**：近くの人（位置情報の報告 + 距離フィルター）、あいさつ（承認/拒否）、トピック、QRスキャン
- **AI アシスタント**：会話要約、タスク実行トレース、RAG ナレッジベース。評価データセットと独立レビュー駆動のイテレーションを完備
- **管理コンソール**：ユーザー/グループ/コンテンツのガバナンス全プロセス
- **負荷テスト一式**：Gatling シミュレーション + Go 製テストプラットフォーム（シナリオ編成、ライブダッシュボード、ledger アーカイブ）。10万オンライン + 15K 同時1対1の混合シナリオ
- **セキュリティ強化**：サービス間内部キー（fail-closed フィルター）、IDOR 修正、シークレットは環境変数のみ
- **CI/CD**：GitLab パイプラインの push 即デプロイ（validate → test → build → deploy、全チェーン約10分）

## リポジトリ構成

| ディレクトリ | 説明 | 主な技術 |
|---|---|---|
| `xzll-im-server` | サーバー側：ゲートウェイ / 認証 / ビジネス / 接続 / ソーシャル / コンソール + 負荷テストモジュール | Java 17、Spring Boot 3、Spring Cloud、Netty、RocketMQ、MySQL、MongoDB、Redis、Nacos |
| `xzll-im-flutter-sdk` | Flutter IM SDK（プロトコル、接続管理、ローカルストレージ、既読管理） | Dart、protobuf、sqflite |
| `xzll-im-flutter-client` | Flutter クライアントアプリ（チャット、モーメンツ、通話、AI アシスタント） | Flutter 3、GetX |
| `xzll-im-console-web` | 管理コンソールのフロントエンド | Vue 3、Vite |
| `xzll-im-ai-service` | AI サービス（アシスタントタスクキュー、RAG、モデル接続） | Python、FastAPI、MongoDB |

## アーキテクチャ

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

## クイックスタート

> ワンコマンドの all-in-one デプロイスクリプトは準備中です。現状はサブディレクトリ単位でデプロイしてください。

```bash
# 1. サーバー側（.env を事前準備：Nacos/Redis/Mongo/内部キーなど。テンプレートは各 compose ファイルを参照）
cd xzll-im-server
docker compose up -d

# 2. AI サービス
cd xzll-im-ai-service
cp .env.example .env   # モデル設定を記入

# 3. クライアント
cd xzll-im-flutter-client
flutter run
```

## 歴史

2024年5月に着手し、1年半を手作業で開発。2025年は「完成したけど、この先は？」という迷いの中でプロジェクトは沈黙。2026年初めに AI コラボレーションを全面導入し、書籍の執筆と並行してシステムをマイクロサービス + AI アシスタント形態へ再構築。2026年10月に全12章が完成し、旧リポジトリでの「再オープンソース化」の約束を果たしました。**完全なストーリー：[STORY.md](./STORY.md)**（中国語）。

## 関連リソース

- 📖 **同名書籍**（清华大学出版社・執筆中・中国語）：プロトコル設計、1対1/グループチャット、音声通話、セキュリティ監査、負荷テスト、AI アシスタントまでの12章
- 💬 **WeChat 公式アカウント**：蝎子莱莱爱打怪

## ライセンス

[Apache-2.0](./LICENSE)。商用ライセンス、プライベートデプロイ、技術サポートは WeChat 公式アカウントまでご連絡ください。
