# スマホだけでゲームサーバーを公開する方法（ポート開放なし・初心者向けガイド）

このガイドでは、**ルーターのポート開放をせず** に Android / iOS スマホから友達とマルチプレイするための手順をわかりやすくまとめています。GameForge アプリ内の **「端末サーバー」→「スマホだけで公開する手順を見る」** からも同じ手順とコピー用コマンドを確認できます。

---

## どれを選べばいい？

```mermaid
flowchart TD
    Q1{"公開する相手は？"}
    Q1 -->|"不特定多数 / URLで誰でも"| P["① playit.gg（無料・ポート開放不要）"]
    Q1 -->|"決まった友達だけ"| T["② Tailscale（公式アプリだけ・最簡単）"]
    Q1 -->|"VPS を持っている / 自動化したい"| R["③ GameForge リレートンネル"]
    Q1 -->|"自宅 Wi-Fi だけで試したい"| U["④ UPnP 自動開放"]
```

| 方法 | ポート開放 | 4G/5G・マンション回線 | コスト | 難易度 |
| --- | --- | --- | --- | --- |
| **① playit.gg** | **不要** | **OK** | 無料枠あり | ★☆☆（おすすめ） |
| **② Tailscale** | **不要** | **OK** | 個人無料 | ★☆☆（最簡単） |
| **③ GameForge リレートンネル** | 自宅側は不要（VPS側のみ許可） | **OK** | VPS 代 | ★★☆ |
| **④ UPnP 自動開放** | 手動は不要（自動） | ×（グローバルIPv4必須） | 無料 | ★☆☆ |

---

## 方法 ①: スマホ単体 × playit.gg（無料・ポート開放不要・4G/5G対応）

世界中のプレイヤーが使える公開アドレス（例: `happy-fox.gl.joinmc.link:12345`）を無料で発行できる定番サービスです。

### 手順
1. **サーバーを起動する**
   - 疎通・ロビー確認の場合: GameForge の **「端末サーバー」** タブで `LANルーム` / `Minecraft Java` / `Minecraft 統合版` を起動。
   - **本格的な Minecraft ワールドを Android 単体で動かす場合**: 後述の「Termux で本格 PaperMC を動かす」を実施。
2. **playit.gg でトンネルを作成する**
   - ブラウザで `https://playit.gg` を開いて無料アカウントを作成。
   - 管理画面から **Add Tunnel** を押し、ゲームの種類を選択：
     - **Minecraft Java**: `TCP` / ローカルポート `25565`
     - **Minecraft 統合版 (Bedrock)**: `UDP` / ローカルポート `19132`
     - **その他カスタム / LAN ルーム**: `TCP` または `UDP` / 対象ポート
3. **playit エージェントを起動する**
   - Android（Termux）で動かす場合：
     ```bash
     pkg update && pkg install proot-distro -y
     proot-distro install ubuntu
     proot-distro login ubuntu
     curl -fsSL https://playit.gg/downloads/playit-linux-aarch64 -o /usr/local/bin/playit
     chmod +x /usr/local/bin/playit
     playit
     ```
   - 表示された認証リンクをブラウザで開いて自分のアカウントとリンクします。
   - ※自宅 PC があれば PC 用 playit アプリでも同じことができます。
4. **GameForge で接続状況を監視・共有する**
   - 発行された公開アドレス（例: `xxx.gl.joinmc.link:12345`）をコピー。
   - GameForge の **「端末サーバー」→「playit.gg / 外部連携」→「外部アドレス登録」** に貼り付けると、**接続OK / 未接続・応答速度 (ms)・Minecraft の MOTD・QRコード共有** がアプリ内からいつでも確認できます。

---

## 方法 ②: スマホ単体 × Tailscale（フレンド限定・公式アプリだけで超簡単）

コマンド操作なしで、自分と友達だけで安全に遊べる VPN 方式です。

### 手順
1. 自分と友達のスマホ（iOS / Android）または PC に **Tailscale** アプリをインストールしてログイン。
2. 自分のネットワークへ友達を招待（または同じアカウントでログイン）。
3. Tailscale を **ON** にした状態で GameForge を開くと、**「playit.gg / 外部連携」** タブに自分の `100.x.y.z` が自動表示されます。
4. `100.x.y.z:<ポート番号>`（例: `100.82.10.5:25565`）を **外部アドレス登録** → **QR共有** で友達に送れば、4G/5G 同士でも接続できます。

---

## 補足: Android 単体で本格的な PaperMC / PocketMine-MP を動かす（Termux）

GameForge 内蔵の Minecraft Java/統合版ミニサーバーは軽量なプロトコル応答・疎通テスト用です。**実際にワールドに入って採掘・建築する本格サーバーを Android 単体で動かす** には Termux を併用します（Play Store 版ではなく F-Droid / GitHub 版推奨）。

```bash
# 1. Java 21 と tmux をインストール
pkg update && pkg install openjdk-21 tmux -y

# 2. サーバーフォルダを作成して PaperMC の jar を置く
mkdir -p ~/mc && cd ~/mc
# (ブラウザ等でダウンロードした paper.jar を配置)

# 3. 通知バーの「Acquire wakelock」を ON にしてから起動
tmux new -s mc
java -Xms1G -Xmx2G -jar paper.jar --nogui
```

初回起動後、`eula.txt` の `eula=false` を `eula=true` に書き換えて再起動し、上記の **playit.gg** または **Tailscale** で公開します。

---

## 方法 ③: GameForge リレートンネル（VPS 1台でアプリから自動化）

安価な VPS（月数百円〜）に本リポジトリの Go バックエンドを 1 台置くと、**外部サービス登録なしでアプリからワンタップ公開** できます。

```bash
git clone https://github.com/Koan0717/ios-game-server-app.git
cd ios-game-server-app
PUBLIC_HOST=<VPSのIPまたはドメイン> docker compose up -d
```

- VPS のファイアウォールで `8080/TCP`（HTTPS 運用なら `443/TCP`）と TCP 転送ポート範囲（`TUNNEL_PORT_MIN`〜`TUNNEL_PORT_MAX`）を許可。
- アプリの **「リレートンネル」** タブに VPS URL を入れて **「外部公開トンネルを開始」** をタップするだけです。

---

## 方法 ④: 自宅 Wi-Fi UPnP 自動開放（中継サーバー不要）

1. 自宅 Wi-Fi に接続した状態で **「UPnP 自動開放」** タブを開く。
2. **「ルーター自動開放 (UPnP)」** をタップすると、対応ルーターを自動探索し、外部ポートを開放してグローバル IP を表示します。
3. 失敗する場合は、ルーターの UPnP 設定が無効か、回線が **4G/5G・CGNAT・MAP-E・DS-Lite** である可能性が高いため、**① playit.gg** または **② Tailscale** に切り替えてください。

---

## つまずきやすいポイント・解決策

- **画面オフで切断される**: Android のアプリ情報 → バッテリー → **「制限なし（最適化を除外）」** に設定（GameForge アプリ内のボタンからも開けます）。
- **playit.gg が「未接続」になる**:
  1. `playit` エージェントが停止していないか確認
  2. playit.gg のトンネル設定の **Local Port** とゲームサーバーのポート番号（例: `25565` / `19132`）が一致しているか確認
  3. サーバー側のプロトコル（Java は `TCP`、統合版は `UDP`）が合っているか確認
- **iOS での制限**: iOS はアプリをバックグラウンドに回すとネットワーク待機が停止するため、スマホ単体で常時稼働させたい場合は **Android 端末**、または **自宅 PC / VPS** の利用をおすすめします。
