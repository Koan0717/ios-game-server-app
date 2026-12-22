# GameForge

iOS・Android・Windows・Web 対応のクロスプラットフォーム **ゲームサーバー管理アプリ（Flutter）** と、Docker / モック / LAN ルーム / ネイティブ実行を統合制御する **Go 1.24 コントロールプレーン** のモノレポです。

## ダウンロード（Android / Windows / iOS）

最新のビルド済みファイルは [GitHub Releases](https://github.com/Koan0717/ios-game-server-app/releases/latest) からダウンロードできます。

| プラットフォーム | 配布形式 | 入手・導入方法 |
| --- | --- | --- |
| **Android** | APK（`arm64-v8a` / `universal`） | [Releases 最新版](https://github.com/Koan0717/ios-game-server-app/releases/latest) から `.apk` をダウンロードしてインストール（通常の実機は `arm64-v8a` 推奨） |
| **Windows (x64)** | ZIP（Go ネイティブ同梱） | [Releases 最新版](https://github.com/Koan0717/ios-game-server-app/releases/latest) から `.zip` を展開し、`GameForge-Start.bat` または `gameforge_app.exe` を起動 |
| **iOS** | App Store / TestFlight（公開準備中） | `PrivacyInfo.xcprivacy`・RGB アイコン・出力コンプライアンス対応済み。今後 TestFlight / App Store から配布予定 |

- 詳細なインストール・Android 本番署名キー設定・iOS App Store 提出手順は [docs/appstore-and-release-guide.md](docs/appstore-and-release-guide.md) を参照してください。
- ダウンロードファイルの整合性はリリース添付の `SHA256SUMS.txt` で確認できます。

---

## English Summary

**GameForge** is a cross-platform game server manager built with **Flutter 3.50 / Riverpod 3.5** (iOS, Android, Web) and a **Go 1.24** control-plane backend. It supports deploying and monitoring 8 server templates (Minecraft Java/Bedrock, Palworld, Terraria, Valheim, Factorio, Custom Docker containers, and built-in WebSocket LAN Rooms), real-time WebSocket console & RCON-style commands, live CPU/RAM/TPS metrics with QR code sharing, whitelist/config/auto-sleep scheduling, real `.tar.gz` backups, JWT auth, multi-host management, an offline **Demo Mode**, and an **on-device LAN Room WebSocket server** on iOS/Android. See [docs/api-contract.md](docs/api-contract.md) for the full camelCase REST/WebSocket contract.

---

## アーキテクチャ概要

```mermaid
flowchart LR
    subgraph Mobile["Flutter App (iOS / Android / Web)"]
        UI["Auth / Dashboard / Wizard\nServer Detail / Hosts / Settings"]
        Demo["DemoGameServerRepository\n(オフライン内蔵シミュレータ)"]
        LanDev["LocalLanServer (IO)\nws://<ip>:<port>/ws"]
    end

    subgraph Backend["Go 1.24 Control Plane (:8080)"]
        API["REST & WebSocket API\n(/api/v1/* + JWT Auth)"]
        Mon["Metrics Monitor (3s ticker)\n& Auto-Sleep Scheduler"]
        Store["Atomic JSON Store\n(DATA_DIR/state.json)"]
        DockerRT["DockerRuntime\n(Unix Socket / unversioned API)"]
        MockRT["MockRuntime\n(Simulator + tar.gz Backups)"]
        RoomRT["RoomRuntime\n(In-Process WS Lobby)"]
    end

    Docker["Docker Engine\n(/var/run/docker.sock)"]

    UI -->|"HTTP / WS (Bearer JWT)"| API
    UI -.->|"デモモード"| Demo
    UI -->|"端末内ホスト (iOS/Android)"| LanDev
    API --> Store
    API --> Mon
    API --> DockerRT
    API --> MockRT
    API --> RoomRT
    DockerRT -->|"GET /_ping, /info, /containers/*"| Docker
```

---

## 機能マトリクス

### 対応ゲームテンプレート（全 8 種）

| テンプレート ID | 名前 | カテゴリ | Docker イメージ | デフォルトポート | プロトコル | 推奨メモリ |
| --- | --- | --- | --- | --- | --- | --- |
| `minecraft-java` | Minecraft Java Edition | `sandbox` | `itzg/minecraft-server` | `25565` | `tcp` | 4096 MB |
| `minecraft-bedrock` | Minecraft Bedrock Edition | `sandbox` | `itzg/minecraft-bedrock-server` | `19132` | `udp` | 2048 MB |
| `palworld` | Palworld Dedicated | `survival` | `thijsvanloef/palworld-server-docker` | `8211` | `udp` | 12288 MB |
| `terraria` | Terraria | `sandbox` | `ryshe/terraria` | `7777` | `tcp` | 2048 MB |
| `valheim` | Valheim | `survival` | `lloesche/valheim-server` | `2456` | `udp` | 4096 MB |
| `factorio` | Factorio | `factory` | `factoriotools/factorio` | `34197` | `udp` | 4096 MB |
| `custom-docker` | Custom Docker Container | `custom` | 任意指定 (`dockerImage` 必須) | `8000` | `tcp+udp` | 2048 MB |
| `lan-room` | LAN Multiplayer Room | `lan` | `builtin/lan-room` (Docker 不要) | `8080` | `ws` | 128 MB |

### 主要機能（5 エリア）

| 機能エリア | 内容 |
| --- | --- |
| **ウィザード & 電源管理** | 3 ステップ作成ウィザード（テンプレート検索/絞り込み → リソース・ポート・カスタム Docker イメージ/環境変数/ボリューム/起動コマンド → 動的設定・ホワイトリスト・自動スリープ）。起動 / 停止 / 再起動 / 削除を一覧・詳細の両方から実行可能。 |
| **リアルタイム WS コンソール & RCON** | `WS /api/v1/servers/{id}/console?token=<jwt>` によるライブログ配信、レベル別カラー表示、自動スクロール、全ログコピー、コマンド履歴、クイックコマンドチップ。Docker では `rcon-cli` / `exec`、モックでは `help` / `list` / `say` / `op` / `deop` / `kick` / `whitelist` / `save-all` / `time set` / `stop` を処理。 |
| **ライブメトリクス & QR 共有** | 3 秒周期の CPU % / メモリ MB / TPS / オンラインプレイヤー数を 60 ポイントリングバッファに保持し、カスタム描画チャートに表示。接続アドレス・プロトコル・ルームコードを QR コードおよび招待テキストでワンタップ共有。 |
| **設定 / ホワイトリスト / 自動スリープ & バックアップ** | `server.properties`・環境変数・ボリューム・起動コマンド編集、ホワイトリスト管理、アイドル時間（`idleMinutes`）および夜間スケジュール（`sleepStartHour`〜`sleepEndHour`、日跨ぎ対応）の自動スリープ、`DATA_DIR/backups/` への `.tar.gz` バックアップ作成・リストア・削除。 |
| **認証 & マルチホスト管理** | bcrypt + HS256 JWT による登録 / ログイン、複数リモート GameForge ホストノードの追加・編集・削除・`Ping` 疎通確認とアクティブホスト切り替え。 |

---

## ディレクトリ構成

```text
.
├── backend/
│   ├── cmd/server/main.go            # エントリーポイント (SIGINT/SIGTERM グレースフル停止)
│   ├── internal/
│   │   ├── api/                      # ServeMux ルーター, CORS, REST/WS ハンドラー & テスト
│   │   ├── auth/                     # bcrypt + HS256 JWT 発行/検証ミドルウェア
│   │   ├── config/                   # 環境変数ロード & jwt.secret 永続化
│   │   ├── models/                   # camelCase 統一データモデル
│   │   ├── monitor/                  # 3s メトリクス収集 & 自動スリープ & テスト
│   │   ├── runtime/                  # Docker / Mock / Room ランタイム & 安全な tar.gz バックアップ
│   │   ├── store/                    # RWMutex + atomic tmp+rename JSON ストア
│   │   └── templates/                # 全 8 種のゲームテンプレート定義
│   ├── Dockerfile                    # Go 1.24 -> Alpine マルチステージビルド
│   ├── go.mod
│   └── go.sum
├── docs/
│   └── api-contract.md               # REST / WebSocket API 仕様書
├── mobile/
│   ├── lib/
│   │   ├── app.dart                  # AuthScreen / HomeShell ルーティング
│   │   ├── main.dart                 # StorageService 初期化 & ProviderScope
│   │   ├── core/                     # テーマ, モデル, Repository, Demo backend, LocalLanServer, Providers
│   │   └── features/
│   │       ├── auth/                 # ログイン / 新規登録 / デモ起動
│   │       ├── dashboard/            # HomeShell, KPI, サーバー一覧, クイック操作
│   │       ├── wizard/               # 3 ステップ作成ウィザード
│   │       ├── hosts/                # マルチホスト管理 & Ping
│   │       ├── settings/             # モード切替, デフォルト自動スリープ, 診断情報
│   │       ├── server_detail/        # 概要 / コンソール / 設定 / バックアップ / チャート / QR 共有
│   │       └── lan_room/             # 端末内 LAN ルームサーバー管理 UI
│   └── test/                         # core / widget / home_flow / control_flow テスト
├── docker-compose.yml
└── README.md
```

---

## クイックスタート 1: アプリ単体・デモモード（サーバー不要）

バックエンドを起動しなくても、アプリ内の **デモモード** で全 8 テンプレート作成・コンソール操作・設定編集・バックアップ・自動スリープ UI をすぐ体験できます。

1. アプリを起動し、認証画面の **「デモモードで今すぐ試す（サーバー不要）」** をタップします。
2. 以下の初期データが入ったオフライン環境（`DemoGameServerRepository`）で即座にログインします。
   - **ホスト（3 台）**: `内蔵デモホスト` / `自宅PC (Docker)` / `Tokyo VPS`
   - **初期サーバー（3 台）**: `マイクラ サバイバル鯖`（稼働中・プレイヤー 3 人）/ `パルワールド フレンド鯖`（スリープ中）/ `Factorio 自動化工場`（停止中）
3. ライブバックエンドで試す場合も、起動時に以下のシードアカウントが自動作成されます。
   - **Email**: `demo@gameforge.app`
   - **Password**: `demo1234`

---

## クイックスタート 2: Go バックエンドの起動

### Docker Compose を使う場合

```bash
docker compose up -d
# ヘルスチェック
curl http://localhost:8080/api/v1/health
```

`docker-compose.yml` は `/var/run/docker.sock` をマウントし、`./data` に状態ファイル（`state.json`）とバックアップ（`backups/`）を永続化します。

### ローカルで直接起動する場合（Go 1.24）

```bash
cd backend
# 自動モード（Docker ソケットへ接続できれば docker、失敗すれば mock）
go run ./cmd/server

# モックモード＋サンプルサーバー付きで起動したい場合
RUNTIME_MODE=mock SEED_SAMPLE_SERVERS=true go run ./cmd/server

# ビルド済み Flutter Web UI と同一ポート (:8080) で 1 プロセス配信する場合
RUNTIME_MODE=mock SEED_SAMPLE_SERVERS=true WEB_DIR=../mobile/build/web go run ./cmd/server
```

> **Note:** `DockerRuntime` は `/v1.41` のような古いバージョン固定プレフィックスを使わず、`http://docker/_ping` や `/info` などの **バージョンレスパス** で Unix ソケット通信するため、Docker Engine API 1.57+ でもそのまま動作します。

### 環境変数一覧

| 変数名 | デフォルト値 | 説明 |
| --- | --- | --- |
| `PORT` | `8080` | HTTP / WebSocket リッスンポート |
| `DATA_DIR` | `./data` | `state.json`、サーバーデータ、`.tar.gz` バックアップ、`jwt.secret` の保存先 |
| `JWT_SECRET` | 自動生成（`DATA_DIR/jwt.secret` に保存） | HS256 JWT 署名シークレット |
| `RUNTIME_MODE` | `auto` | `auto`（Docker 疎通可なら `docker`、不可なら `mock`）/ `docker` / `mock` |
| `PUBLIC_HOST` | `127.0.0.1` | レスポンスの `connectAddress` およびリレートンネル URL に埋め込むホスト名または IP |
| `PUBLIC_SCHEME` | `http` | 外部公開トンネル URL のスキーム（`http` または `https` / `ws`・`wss` 自動変換） |
| `TUNNEL_PORT_MIN` | `0` | リレートンネル TCP 転送用ポート範囲の下限（`0` は自動割当） |
| `TUNNEL_PORT_MAX` | `0` | リレートンネル TCP 転送用ポート範囲の上限（`0` は自動割当） |
| `DOCKER_SOCK` | `/var/run/docker.sock` | Docker Engine Unix ソケットパス |
| `SEED_SAMPLE_SERVERS` | `false` | `true` のとき空のストアにサンプルサーバーを初期投入 |
| `WEB_DIR` | `""`（無効） | ビルド済み Flutter Web などの静的ファイル配信ディレクトリ（SPA フォールバック対応・`/api/*` は JSON 404） |

---

## クイックスタート 3: Flutter アプリのセットアップ・ビルド

必要環境: Flutter 3.50+ / Dart 3.14+（依存パッケージは `flutter pub get` で解決済み。`flutter_riverpod` 3.5.0、`http`、`web_socket_channel`、`shared_preferences`、`qr_flutter`、`intl` を使用）。

```bash
cd mobile
flutter pub get

# 接続先やエミュレータに合わせて起動
flutter run
```

### プラットフォーム別メモ

- **Android（実機 / エミュレータ）**
  - `AndroidManifest.xml` に `INTERNET`、`ACCESS_NETWORK_STATE`、`ACCESS_WIFI_STATE`、`CHANGE_WIFI_MULTICAST_STATE` および `android:usesCleartextTraffic="true"` を設定済みです。
  - **Android エミュレータからホスト PC のバックエンドへ接続する場合** は、認証画面の URL に `http://10.0.2.2:8080` を指定してください。
  - デバッグ APK ビルド: `flutter build apk --debug`
- **iOS（Xcode / 実機）**
  - `ios/Runner/Info.plist` に `CFBundleDisplayName = "GameForge"`、`NSLocalNetworkUsageDescription`、`NSBonjourServices`（`_gameforge._tcp`, `_http._tcp`）、`NSAppTransportSecurity`（`NSAllowsLocalNetworking = true`）を設定済みです。
  - 実機でローカル LAN バックエンドや端末内 LAN ルームサーバーを使う場合は、初回起動時の「ローカルネットワーク」許可ダイアログを許可してください。
- **Web ビルド**
  - 条件付きエクスポート（`local_lan_server.dart` -> `local_lan_server_io.dart` / `local_lan_server_stub.dart`）により `dart:io` 依存なくクリーンにビルドできます。
  - Web ブラウザのサンドボックス制約により **端末内 LAN ルームサーバーは非対応**（`isSupported = false`）ですが、リモートバックエンドの `lan-room` テンプレートやデモモードはそのまま利用できます。
  - ビルド: `flutter build web`（ビルド後に `WEB_DIR=../mobile/build/web go run ./cmd/server` を実行すれば、Go バックエンド単体・1 URL `http://localhost:8080` で Web UI と API を同時配信できます）

---

## 端末単体サーバー（Android / iOS）と外部接続

**端末サーバー** タブ（旧 LAN ルーム）では、PC や VPS なしでもスマートフォン単体で以下のサーバーを起動できます。

- **LANルーム (WS)**: 軽量 WebSocket マルチプレイヤーロビー（6 桁ルームコード・チャット・レディ管理・QR 共有・ループバックテストプレイヤー参加）
- **Minecraft Java (TCP SLP)**: 実 TCP ソケットでサーバーリスト疎通（1.21.4 / プロトコル 769）と Ping/Pong に応答
- **Minecraft 統合版 (UDP RakNet)**: 実 UDP ソケット（19132 など）で RakNet Unconnected Pong（`MCPE;...`）に応答
- **Android バックグラウンド維持**: `GameServerForegroundService`（`dataSync`）＋ `PARTIAL_WAKE_LOCK` ＋ `WIFI_MODE_FULL_LOW_LATENCY` により、アプリ切替・画面 OFF 時もサーバーを維持。アプリ上からバッテリー最適化除外設定へワンタップで遷移可能
- **iOS 端末単体ホスティング**: `isIdleTimerDisabled` による **画面スリープ防止** スイッチと `beginBackgroundTask` 猶予タスクで、iOS 端末上でも LAN ルーム / MC Java / MC 統合版ミニサーバーを起動可能（長時間のバックグラウンド常時稼働は OS 制限のため画面点灯維持または Android / PC / VPS を推奨）
- **端末ハードウェア監視（Android / iOS）**: `DeviceTelemetryCard` に CPU（使用率・コア数・MHz）、温度 / サーマル状態（Android: CPU/電池 °C、iOS: `thermalState`）・バッテリー残量、RAM 使用量/空き容量、ストレージ容量を表示（更新ボタン・高温警告あり）
- **端末サーバー コンソール**: `DeviceConsolePanel` から `help`, `status`, `ip`, `list`, `say`, `motd`, `maxplayers`, `kick`, `whitelist`, `start-game`, `reset-game`, `stop`, `clear` を実行して稼働中サーバーを即時制御可能（履歴操作・クイックコマンド・ログコピー対応）

### 外部接続（インターネット公開）

初心者向けの詳しい手順（**スマホ単体 × playit.gg / Tailscale / Termux / VPS**・ポート開放不要）は **[docs/mobile-external-setup-guide.md](docs/mobile-external-setup-guide.md)** にまとめています。アプリ内の **「端末サーバー」→「スマホだけで公開する手順を見る」** からも確認できます。

1. **playit.gg / Tailscale 外部連携モニター**: `playit.gg`・`Tailscale`（`100.x.y.z` 自動検出）・`Cloudflare Tunnel`・カスタム公開アドレスを登録し、**接続OK / 未接続・応答速度 (ms)・Minecraft MOTD・QR共有** をリアルタイムに確認できます。
2. **リレートンネル（推奨・4G/5G・CGNAT 対応）**: Go バックエンド（`GET /api/v1/tunnel/register`）へアウトバウンド WebSocket トンネルを張り、ポート開放不要で外部プレイヤー向け URL（`/t/{id}/ws`, `/t/{id}/info`）および TCP アドレスを自動発行します（`PUBLIC_HOST` / `PUBLIC_SCHEME` / `TUNNEL_PORT_MIN` / `TUNNEL_PORT_MAX` でカスタマイズ可能）。
3. **UPnP 自動開放（自宅 Wi-Fi ルーター）**: 純 Dart SSDP + SOAP でルーターを探索し、外部ポートの自動マッピングとグローバル IP 表示を行います（モバイル回線・CGNAT 環境では playit.gg / Tailscale / リレートンネルを案内）。
4. **Termux フル版ガイド（Android）/ MOD・PC 連携（iOS）**: Android 単体で Forge / NeoForge / Fabric / PaperMC を動かすための Termux セットアップコマンド（Java 21/17/11/8・RAM 選択連動）をワンタップコピーできます。iOS では OS 制限により `Termux フル版` タブを自動で非表示にし、`MOD / PC連携` から Windows / PC / VPS 向け MOD サーバー作成画面へ遷移できます。

---

## Windows 専用デスクトップソフト（RAM / CPU 割り当て・ネイティブ起動）

Docker 不要で Windows PC 上に Java / MOD サーバー（Forge / NeoForge / Fabric / Paper / Purpur / Spigot / Quilt）を構築・管理できる専用デスクトップアプリを同梱しています。

- **ビルド済みパッケージ**: GitHub Actions の **`gameforge-windows-x64`** アーティファクト（ZIP）を展開し、**`GameForge-Start.bat`** をダブルクリックすると、Go ネイティブバックエンド（`RUNTIME_MODE=native`）と Flutter Windows アプリ（`gameforge_app.exe`）が自動起動します。
- **Windows サーバー構築スタジオ（`NavigationRail` の `Windows構築` タブ）**:
  - PC の OS・CPU コア数・搭載/空き RAM・インストール済み Java（Eclipse Adoptium / Microsoft / Oracle 等）を自動検出
  - **メモリー (RAM) 割り当て**: ワンタッププリセット（2〜16 GB）、最小 **`-Xms`** / 最大 **`-Xmx`** スライダー、PC 搭載 RAM 比メーター（75% 超で警告）、CPU コア上限、**Aikar's G1GC 最適化フラグ**
  - **Java バージョン (21 / 17 / 11 / 8) & MOD ローダー**: MC バージョンを選ぶと推奨 Java が自動選択され、`eula.txt` / `server.properties` / `user_jvm_args.txt` / `mods/` / `start.bat`（Forge/NeoForge の `win_args.txt` 対応）/ `gameforge-server.json` を一括生成してローカル起動・ライブコンソール操作が可能
- **ローカルビルド（Windows + PowerShell）**:
  ```powershell
  ./scripts/build-windows.ps1
  # 出力: dist/gameforge-windows-x64.zip
  ```

---

## API 仕様書

すべての REST / WebSocket エンドポイント、camelCase JSON スキーマ、自動スリープルール、リレートンネルプロトコルは [docs/api-contract.md](docs/api-contract.md) にまとめています。

- 公開エンドポイント: `GET /api/v1/health`, `POST /api/v1/auth/register`, `POST /api/v1/auth/login`, `GET /api/v1/templates`, `GET /api/v1/rooms/{serverId}`, `WS /api/v1/rooms/{serverId}/ws?player=<name>`, `GET /api/v1/tunnels`, `WS /api/v1/tunnel/register`, `GET /t/{tunnelId}/info`, `GET /t/{tunnelId}/health`, `WS /t/{tunnelId}/ws`
- 要認証エンドポイント: `Authorization: Bearer <jwt>`（`WS /api/v1/servers/{id}/console?token=<jwt>` はクエリパラメータも受付）

---

## セキュリティ上の注意

- **`JWT_SECRET`**: 本番運用時は必ず十分に長いランダムな `JWT_SECRET` を環境変数で設定してください（未指定時は `DATA_DIR/jwt.secret` に自動生成・保存されます）。
- **Docker ソケットのマウント**: `/var/run/docker.sock` はホスト上の強い権限と同等です。信頼できる管理環境のみで使用し、API をインターネットに直接公開する場合はリバースプロキシ（HTTPS / TLS 終端）とアクセス制限を併用してください。
- **平文 HTTP / LAN 通信**: ローカル開発・LAN 接続の利便性のため `usesCleartextTraffic="true"` / `NSAllowsLocalNetworking=true` を有効化しています。外部ネットワーク経由で運用する場合は `https://` / `wss://` を利用してください。
- **シードアカウント**: 本番デプロイ時は `demo@gameforge.app` / `demo1234` をそのまま公開運用しないでください。

---

## 検証コマンド

```bash
# バックエンド
cd backend
go vet ./...
go test -v -race ./...
go build -o /tmp/gameforge-server ./cmd/server

# Flutter アプリ
cd ../mobile
flutter analyze
flutter test
flutter build apk --debug
flutter build web
```
