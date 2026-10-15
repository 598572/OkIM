<p align="center">
<a href="./README.md">简体中文</a> | <a href="./README_EN.md">English</a> | 日本語 | <a href="./README_AR.md">العربية</a> | <a href="./README_ES.md">Español</a> | <a href="./README_RU.md">Русский</a>
</p>

<h1 align="center">OkIM</h1>

<p align="center">
ゼロから作り上げたプロダクションレベルのインスタントメッセージングシステム：Spring Cloud マイクロサービス + Flutter フルスタック（SDK / アプリ / 管理コンソール）+ AI アシスタント<br>
《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》の付属ソースコード
</p>

## 書籍対応バージョン

本書では既存のV1をV2へ発展させます。Gitタグ`v2`は本書完成時のV2の状態を固定して保存します。学習にはこのタグまたは付属ソースコードを使用してください。以後の開発はこの版を基にデフォルトブランチで継続し、`v2`タグは変更しません。各章の途中段階は付属資料の`repos/branches.md`を参照してください。

<p align="center">
<a href="https://github.com/598572/OkIM/stargazers"><img src="https://img.shields.io/github/stars/598572/OkIM?style=for-the-badge&logo=github" alt="Stars"></a>
<a href="https://github.com/598572/OkIM/network/members"><img src="https://img.shields.io/github/forks/598572/OkIM?style=for-the-badge&logo=github" alt="Forks"></a>
<a href="./LICENSE"><img src="https://img.shields.io/badge/License-Community%20Learning-blue?style=for-the-badge" alt="License"></a>
<img src="https://img.shields.io/badge/Java-17-orange?style=for-the-badge&logo=openjdk&logoColor=white" alt="Java 17">
<img src="https://img.shields.io/badge/Spring%20Boot-3.x-brightgreen?style=for-the-badge&logo=springboot&logoColor=white" alt="Spring Boot 3">
<img src="https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter 3">
</p>

> 名前について：プロジェクトの旧名は XZLL-IM、現在は **OkIM** です。サブディレクトリは `xzll-im-*` の命名をそのまま使い、コード内コンポーネント（`OkColors` / `OkRadius` / `OkSheet`…）は Ok プレフィックスを採用しています。

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM: one command boots a full production-grade IM system; chat mock shows the verified end-to-end flow">
</p>

## ✨ できること

- **1対1 / グループチャット**：既読管理（1対1はメッセージ単位、グループはウォーターマーク方式）、メッセージローミング、オフライン同期、転送/まとめて転送、@メンション
- **モーメンツ（朋友圈）**：WeChat級の作り込み——9分割画像投稿、時刻表示、いいねウォール、スレッド型コメント、スティッキーコメントバー
- **音声/ビデオ通話**：WebRTC シグナリング + 堅牢性対策（切断後の再接続、着信競合、通話品質）
- **発見ページ**：近くの人（位置情報の報告 + 距離フィルター）、あいさつ（承認/拒否）、トピック、QRスキャン
- **AI アシスタント**：会話要約、タスク実行トレース、RAG ナレッジベース。評価データセットと独立レビュー駆動のイテレーションを完備
- **管理コンソール**：ユーザー/グループ/コンテンツのガバナンス全プロセス
- **負荷テスト一式**：Gatling シミュレーション + Go 製テストプラットフォーム（シナリオ編成、ライブダッシュボード、ledger アーカイブ）。10万オンライン + 15K 同時1対1の混合シナリオ
- **セキュリティ強化**：サービス間内部キー（fail-closed フィルター）、IDOR 修正、シークレットは環境変数のみ
- **CI/CD**：GitLab パイプラインの push 即デプロイ（validate → test → build → deploy、全チェーン約10分）

## 🏆 技術ハイライト

> IM の「欺瞞性」は誰にでも書けそうに見えること。デモとプロダクションの差は、Java と JavaScript の差より大きいかもしれません。この表は2年間の実戦の末にたどり着いた核心設計です。

| 課題 | 難しい理由 | 解法 |
|---|---|---|
| メッセージ損失ゼロ | ネットワーク揺らぎ・サーバ再起動・クライアント崩溃のどの段階でも喪失の可能性 | Redis ZSet 遅延リトライキュー + RocketMQ 永続化フォールバック、5s→30s→300s の段階的リトライ |
| メッセージ重複排除 | リトライ・再送・再接続のすべてが重複を生む | デュアル ID：`clientMsgId`（UUID）でクライアント側重複排除 + `msgId`（Snowflake）でソート |
| 既読ストーム | 1件ずつの ACK が帯域を圧迫 | ウォーターマーク方式：`lastReadMsgId` 1つ送るだけでサーバが一括反映 |
| 再接続 | モバイル回線の Wi-Fi↔4G 切替が頻繁、再接続時に損失は許されない | 指数バックオフ再接続（1s→30s）+ 送信待ちキュー `_pendingSends` の自動フラッシュ |
| プロトコルオーバーヘッド | JSON は大きく解析も遅い、高頻度ではボトルネック | Protobuf エンベロープ + `fixed64`/`bytes` のフィールド最適化、chatId は動的計算で非送信 |
| クロスノード配信 | 送受信者が異なる接続ノードにいる | 3層ルーティング：ローカル直 push → gRPC 転送 → オフラインは push-pull |
| グループ一斉配信 | 500人グループへ1メッセージを全員へ | RocketMQ ブロードキャスト消費、各 im-connect はローカル接続分のみ push、読み取り拡散で保存は1コピー |

## 📂 リポジトリ構成

| ディレクトリ | 説明 | 主な技術 |
|---|---|---|
| `xzll-im-server` | サーバー側：ゲートウェイ / 認証 / ビジネス / 接続 / ソーシャル / コンソール + 負荷テストモジュール | Java 17、Spring Boot 3、Spring Cloud、Netty、RocketMQ、MySQL、MongoDB、Redis、Nacos |
| `xzll-im-flutter-sdk` | Flutter IM SDK（プロトコル、接続管理、ローカルストレージ、既読管理） | Dart、protobuf、sqflite |
| `xzll-im-flutter-client` | Flutter クライアントアプリ（チャット、モーメンツ、通話、AI アシスタント） | Flutter 3、GetX |
| `xzll-im-console-web` | 管理コンソールのフロントエンド | Vue 3、Vite |
| `xzll-im-ai-service` | AI サービス（アシスタントタスクキュー、RAG、モデル接続） | Python、FastAPI、MongoDB |

## 🏛️ アーキテクチャ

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

## 🚀 クイックスタート

> 一键部署脚本已就绪（beta）——`sudo ./deploy/install.sh`（Docker / systemd 双模式，说明见中文或英文 README）。

```bash
git clone --branch v2 https://github.com/598572/OkIM && cd OkIM
sudo ./deploy/install.sh
```
bash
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

## 🗺️ ロードマップ

- [x] monorepo 統合 + 6言語 README
- [x] ワンコマンド `deploy/install.sh`（Docker / systemd 両モード）
- [x] Linux 実機での全链検証（登録 / ログイン / 友達 / 実機メッセージ ✓）
- [ ] 実機スクリーンショットとデモ GIF
- [ ] uniapp SDK
- [ ] 英語ドキュメントの整備

## 📜 歴史

2024年5月に着手し、1年半を手作業で開発。2025年は「完成したけど、この先は？」という迷いの中でプロジェクトは沈黙。2026年初めに AI コラボレーションを全面導入し、書籍の執筆と並行してシステムをマイクロサービス + AI アシスタント形態へ再構築。2026年10月に原稿が完成し、書籍の付属コードをOkIMとして公開しました。**完全なストーリー：[STORY.md](./STORY.md)**（中国語）。

## 🤝 コントリビューション

Issue と PR を歓迎します。提出前に `flutter analyze` / `mvn test` の通過を確認してください。アーキテクチャやプロトコルに関わる変更は、まず Issue でご相談ください。

## ⭐ Star 履歴

[![Star History Chart](https://api.star-history.com/svg?repos=598572/OkIM&type=Date)](https://star-history.com/#598572/OkIM&Date)

## 📮 コミュニティと関連リソース

- 💬 **WeChat 公式アカウント**：蝎子莱莱爱打怪
- 📝 **技術長文**：[Juejin（掘金）](https://juejin.cn/user/1239904847403927/posts)（IM 深掘りシリーズ + AI 協作実践、中国語）
- 📖 **関連書籍**（清华大学出版社・中国語）：プロトコル設計から 1対1/グループチャット、音声通話、セキュリティ監査、負荷テスト、AI アシスタントまでの13章

## 📄 ライセンス

本プロジェクトはOkIMコミュニティ学習ライセンスを採用し、非商用の学習・教育・研究・実験に無料で利用できます。対象となる内容の商用利用には事前の書面による許可が必要です。詳細はLICENSE、第三者の資料についてはNOTICE.mdをご覧ください。連絡先：WeChat h15230853779。
