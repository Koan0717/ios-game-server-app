# GameForge Android テスト報告書

- 対象: sh-sunfaded/ios-game-server-app（Android 版）
- 手順書: docs/android-test-claude-code-guide.md
- 実施ブランチ: docs/android-test-guide
- 状態: Phase 4 実施済み（未実施・一部を含む）。コミットは未実施

## 1. 実施環境

| 項目 | 内容 |
| --- | --- |
| OS | Fedora Linux 45 (KDE, Wayland), kernel 7.3.9 |
| Flutter | 3.50.4 (stable) / Dart 3.14.4 |
| JDK | OpenJDK 25.0.5（手順書は Java 17。ユーザー判断で既定の JDK 25 を使用） |
| Android SDK | platform android-35 / 36 / 37, build-tools 36.0.0, CMake 3.22.1 |
| 実機 | motorola edge 40 neo（ZY22L9ZWRR）, Android 15 (API 35), arm64-v8a, 1080x2400 |
| エミュレータ | 未使用（AVD: Medium_Phone_API_37.0 は未起動） |
| SELinux | Enforcing |
| 端末 LAN IP | 192.168.11.29（PC: 192.168.11.25） |

## 2. Phase ごとの成否

| Phase | 結果 | 備考 |
| --- | --- | --- |
| 0 環境確認 | 成功（JDK のみ逸脱） | Flutter 3.50.4 を ~/development に導入（SHA-256 照合済）。ライセンス承諾済 |
| 1 依存解決・静解析・テスト | 成功 | analyze: issue なし。test: 41/41 成功 |
| 2 APK ビルド | 成功 | debug / release / split-per-abi すべて成功 |
| 3 インストール・起動・ログ | 成功 | 起動後クラッシュなし。認証画面表示を確認 |
| 4 テストケース | 実施済み | 判定は下表。成功 14 / 失敗 2 / 一部 6 / 未実施 多数 |

## 3. テストケース判定表

判定: 成功 / 失敗 / 一部（確認範囲を限定）/ 未実施

### A. ビルド・配布

| ID | 判定 | 根拠・備考 |
| --- | --- | --- |
| A1 | 未実施 | 手順書は `SHA256SUMS.txt` を想定。リポジトリに無く、CI は `SHA256SUMS-android.txt` を生成。公開リリースも無し |
| A2 | 成功 | arm64-v8a release APK を実機に上書きインストール（Success）。primaryCpuAbi=arm64-v8a, versionCode=2001 |
| A3 | 未実施 | エミュレータ未使用 |
| A4 | 未実施（条件不成立） | debug 署名と release 署名がともに Android Debug 証明書のため署名不一致が発生せず、上書きは成功した。本番キーストア設定後に再検証が必要 |
| A5 | 成功 | analyze / test / build apk --release が通過 |

### B. 基本動作

| ID | 判定 | 根拠・備考 |
| --- | --- | --- |
| B1 | 成功 | デモモードログイン → ダッシュボード表示（b1-after-demo-tap.png） |
| B2 | 成功 | KPI（稼働 1/3 台、3 人オンライン、14 GB / 8 コア）とサンプルサーバーを表示 |
| B3 | 成功 | 作成ウィザードで「Minecraft Java」テンプレートから「作成のみ」で作成。一覧・詳細に反映（b3-after-create.png）。作成したサーバーは残っている |
| B4 | 一部 | 詳細画面の 5 タブ（概要/コンソール/内部管理/設定/バックアップ）すべて切替可能・クラッシュなし。手順書の「チャート」「QR」は独立タブではなく、概要のリアルタイムメトリクスと接続情報の QR 共有ボタンとして存在 |
| B5 | 成功 | コンソールで `help` を実行し、CMD/INFO のログ出力を確認。レベル別カラー・コピーは未確認 |
| B6 | 一部 | 端末サーバー画面の横画面表示を確認（崩れなし）。小画面・大画面は未確認 |

### C. Android 固有機能（実機）

| ID | 判定 | 根拠・備考 |
| --- | --- | --- |
| C1 | 一部 | LAN ルーム開始（ルームコード EV69U5 / W5KFA9）まで確認。チャット・レディ・ゲーム開始・停止は未実施 |
| C2 | 成功 | Minecraft Java サーバー起動。PC から TCP 25565 に SLP Status 要求を送信し、JSON 応答を受信（`1.21.4 (GameForge)`, max 10）。端末のパケットログにも応答を記録 |
| C3 | 成功 | Minecraft 統合版サーバー起動。PC から UDP 19132 に RakNet Unconnected Ping を送信し、`MCPE;GameForge Android Server;…;1.21.50…` の Pong を受信 |
| C4 | 失敗 | FGS は起動（isForeground=true, type=dataSync）し、ongoing 通知を登録。しかし通知は通知シェードに表示されない（`POST_NOTIFICATIONS` 未許可、チャネル importance=NONE）。c6b-shade.png |
| C5 | 成功 | 画面 OFF（Dozing）30 秒後もプロセス・FGS 維持。`GameForge::ServerWakeLock` と `GameForge::ServerWifiLock` を保持。ルームポート 19135 は LISTEN、PC から TCP 接続成功 |
| C6 | 未実施（前提不成立） | C4 の通知が表示されないため、通知タップ・復帰は実施できず |
| C7 | 成功 | ルーム停止後、FGS 停止・WakeLock/WifiLock 解放・通知記録なしを確認 |
| C8 | 失敗 | `POST_NOTIFICATIONS` はマニフェストに宣言されているが、実行時の権限要求が実装されていない（Dart/Kotlin で `requestPermissions` / `requestNotificationPermission` の呼び出し無し）。アプリデータ消去後の新規起動でもダイアログは表示されず、許可・拒否の両パターンを確認できなかった |
| C9 | 成功 | 「バッテリー最適化を除外（推奨）」で Android 設定画面が開くことを確認。ただし開いたのは「アプリのバッテリー使用量」画面で、最適化除外ダイアログではない（c9-battery-opt.png） |
| C10 | 成功 | テレメトリカードに CPU（8 コア）、温度/電池（26.9°C, 15%）、RAM（5.5/7.3 GB）、ストレージ（77.2 GB 空き）を表示 |
| C11 | 一部 | 内部管理タブに MOD (.jar)、ワールド（読込・新規・削除・一覧更新）、ファイルアプリからの追加が表示。SAF ピッカー（documentsui）の起動を確認（c11-saf-picker.png）。50MB 超のエラーは未確認 |
| C12 | 未実施 | keep-awake スイッチを画面上で特定できず |

### D. ネットワーク・外部接続

| ID | 判定 | 根拠・備考 |
| --- | --- | --- |
| D1 | 一部 | 端末 LAN のルームポート（19135）へ PC から TCP 接続成功。LAN 内 HTTP バックエンド（cleartext）への接続は未確認 |
| D2 | 一部 | playit.gg / Tailscale の登録エントリに「接続OK 28ms / 16ms」を表示。ただし登録済みアドレスが `*.example` の見本データのため、実際の疎通確認にはなっていない |
| D3 | 未実施 | 外部アドレス登録・リレートンネル・QR 発行は未実施 |
| D4 | 未実施 | UPnP 自動開放の案内は未確認 |

### E. 例外・境界

| ID | 判定 | 根拠・備考 |
| --- | --- | --- |
| E1 | 成功 | バックエンド未起動（127.0.0.1:8080）でライブ接続 → 「セッションの確認に失敗しました / ApiException(0): ネットワークエラー: Connection refused」と再試行・ログイン画面へ戻る・デモモードで開くの操作を表示。クラッシュなし（e1-backend-down-2.png） |
| E2 | 成功 | 空欄でログイン送信 → 「有効なメールアドレスを入力してください」「パスワードは4文字以上で入力してください」を表示（e2-empty-submit.png） |
| E3 | 未実施 | 50MB 超のファイル準備なし |
| E4 | 未実施 | adb shell からは前景アプリのプロセスを kill できない（Operation not permitted）。root 環境が必要 |
| E5 | 未実施 | Android 14 以上の dataSync 長時間稼働は未検証。なお logcat に ActivityManager の「Stop FGS timeout」が 1 件記録されている（19:02:09）。原因は未調査 |

## 4. 証跡の保存場所

ローカル（リポジトリ外）: `/home/user/android-test-evidence/`

- `logcat-full-launch.txt`: 起動時 20 秒の logcat
- `launch.png`: 起動直後の認証画面
- `b1-after-demo-tap.png`: デモモードログイン後のダッシュボード
- `c-device-server-tab.png` / `ui-device-tab.xml`: 端末サーバータブ
- `c4-room-started.png` / `c4b-room-restarted.png`: LAN ルーム開始後
- `c6b-shade.png`: 通知シェード（GameForge の通知は非表示）
- `c7-stopped.png`: ルーム停止後
- `c8-after-start-fresh.png`: 新規起動後のルーム開始（権限ダイアログなし）
- `c9-battery-opt.png`: バッテリー最適化ボタン後の設定画面
- `c2-mc-java-running.png` / `c3-bedrock-running.png`: Minecraft 起動後
- `b5-console-help.png`: コンソール help 実行結果
- `b6-landscape.png`: 横画面表示
- `b3-after-create.png`: サーバー作成後の詳細画面
- `b4-tab-*.png` / `b4-internal-mgmt.png`: 詳細タブ
- `c11-saf-picker.png`: ファイルアプリ（SAF）ピッカー
- `e1-backend-down-2.png`: バックエンド未起動時のエラー表示
- `e2-empty-submit.png`: 空欄送信時のバリデーション

## 5. 失敗・要対応事項

1. **C4: 通知が表示されない**: `POST_NOTIFICATIONS` が未許可で、チャネル importance が NONE。FGS の通知が見えないため、サーバー稼働中であることをユーザーが把握できない。
2. **C8: 通知権限の要求が未実装**: マニフェストに宣言されているが、ランタイム要求が無いため、Android 13 以上で許可ダイアログが出ない。C4 の原因と同じ。対応として、初回のサーバー開始時に権限を要求し、拒否された場合の案内を表示すること。
3. **A1: 名称の不一致**: 手順書の `SHA256SUMS.txt` と CI の `SHA256SUMS-android.txt` を統一すること。
4. **A4: 署名**: リリース APK がデバッグ署名。本番キーストア設定後に署名不一致テストを再実施すること。
5. **C9: 遷移先**: バッテリー最適化ボタンが「アプリのバッテリー使用量」画面を開く。意図どおりの「最適化除外」ダイアログになっているか確認すること。
6. **D2: 疎通表示**: 接続OK の表示は見本データのエントリに対するもの。実アドレス登録時の挙動を確認すること。
7. **テスト警告**: `mobile/test/control_flow_test.dart:379` で hit test 警告（非致命）。タップ対象がオフスクリーンまたは被覆されている可能性がある。
8. **JDK**: Java 17 未導入のまま検証。Gradle 設定は JVM 17 指定のため、JDK 17 環境での再確認を推奨。
9. **Flutter PATH**: `~/development/flutter/bin` が PATH に未登録（~/.bashrc への追記は未実施）。
10. **端末の状態**: 端末上に作成した「Minecraft Java サーバー」（作成のみ）が残っている。Bedrock 統合版サーバーも稼働中のまま。テスト後に停止・削除が必要。

## 6. 残課題

- 未実施: A1, A3, A4, C6, C12, D3, D4, E3, E4, E5
- 一部: B4, B6, C1, C11, D1, D2
- 失敗の修正（C4, C8）後に、通知表示・権限ダイアログ・C6（通知タップ）を再実施すること

## 7. Phase 6: バックエンド接続試験

### 環境
- バックエンド: Go 1.27.5 / `RUNTIME_MODE=mock SEED_SAMPLE_SERVERS=true PORT=8080`（PC 側 `backend/`）
- 接続経路: 端末 → PC は Wi-Fi 経由の LAN（192.168.11.25:8080）を第一候補としたが、後述の理由で `adb reverse tcp:8080 tcp:8080` による USB 経由（端末側 `http://127.0.0.1:8080`）で実施
- 端末: motorola edge 40 neo（ZY22L9ZWRR）, Android 15
- Java: JDK 25 のまま（Java 17 は Fedora 45 のリポジトリに無いため未導入）

### 判定

| ID | 判定 | 根拠・備考 |
| --- | --- | --- |
| B1 | 成功 | ログイン後、ダッシュボードにサンプルサーバー 3 台（Survival SMP 停止中、Palworld Friends スリープ、Factory MegaBase）を表示（p6-login-10.png） |
| B2 | 未実施 | サーバー作成・起動・コンソール・設定・バックアップ・停止・削除は未実施 |
| B3 | 未実施 | 3 秒周期のメトリクス更新は未確認 |
| B4 | 成功（一部） | API（`/servers`、`/auth/me`）の結果とアプリの表示が一致（名前・状態・稼働数 0/3）。メトリクス値の一致は未確認 |
| B5 | 成功 | バックエンド停止後、「サーバー一覧の取得に失敗しました / ネットワークエラー: Connection closed…」と再試行ボタンを表示。クラッシュなし（p6-b5-backend-down.png） |

### 発見された問題

1. **バックエンド: 再起動後にデモユーザーのパスワードが失われる**（重大）
   - `models.User.PasswordHash` が `json:"-"` のため `state.json` に保存されない。
   - 再起動後はユーザーが読み込まれ、`seedDemoUser` は既存ユーザーがあるため再作成しない。その結果、`demo@gameforge.app / demo1234` が `invalid email or password` で失敗する。
   - 一時回避: `state.json` を退避して再起動（テストデータのみ）。修正が必要。
2. **ネットワーク: 端末から PC への LAN 受信接続が不可**
   - PC → 端末は ping・TCP とも成功。端末 → PC は ping・TCP とも失敗（firewalld の public ゾーンで 8080 を開けても改善せず）。
   - 原因は Wi-Fi ルーターのクライアント分離、またはルーターの設定と推定。PC 側では root 無しに切り分けできなかった。
   - 回避: `adb reverse` で USB 経由に切り替え。ルーター設定の変更は未実施。
3. **アプリ: 認証画面の URL 入力**
   - 日本語 IME が有効なとき、URL の入力に文字が混入する（`ぬ` が入る、`80808080` が追加される）。ASCII の入力モードで入力する運用が必要。
4. **firewalld のルール**: 8080/tcp を public ゾーンに一時追加済み（ランタイムのみ、`--permanent` 未実施）。

### 証跡
- `p6-login-10.png`: ログイン後のダッシュボード（B1、B4）
- `p6-b5-backend-down.png`: バックエンド停止後のエラー表示（B5）
- `p6-login-8.png` 〜 `p6-login-9.png`: 認証失敗・URL 誤入力時の画面（問題 1〜3 の再現）

### 残課題
- B2、B3 の実施（バックエンド再起動後）
- 問題 1 の修正（PasswordHash の永続化またはシード時の再設定）
- 問題 2 の恒久対応（ルーター設定、または LAN 接続の確認）
- Java 17 の導入（手順書の要件）

## 8. Phase 6 続き: B2・B3 試験（端末操作 + API 照合）

対象サーバー: `srv_af1dd76e`（Minecraft Java Edition、端末上で作成・削除）。接続は `adb reverse`（端末 127.0.0.1:8080 → PC 8080）。

| ID | 判定 | 根拠・備考 |
| --- | --- | --- |
| B2 作成 | 成功 | ウィザードで「作成して起動」→ 稼働中。API にも `running` で反映 |
| B2 起動 | 成功 | 作成と同時に起動 |
| B2 コンソール | 成功（再起動後に確認） | `help` の応答（Available commands…）を表示。初回はバックエンド再起動の影響で「server is not running」となり、サーバーを API で再起動後に成功 |
| B2 設定 | 成功（問題あり） | `max-players` を 20 → 12 に変更し保存。ただし IME により全角「１２」で保存された（問題 A） |
| B2 ホワイトリスト | 未実施 | `white-list` の切替は未実施 |
| B2 バックアップ | 成功 | 「今すぐバックアップ作成」→ API に `bkp_d1280c08`（手動バックアップ）が反映 |
| B2 停止 | 成功 | 停止 → API `stopped` |
| B2 削除 | 成功 | 確認ダイアログ → 削除 → API で 404 |
| B3 更新周期 | 成功（API） | `/servers/{id}/metrics` の `current.timestamp` が 3 秒ごとに更新（11:51:44 → 11:51:47） |
| B3 アプリ表示 | 失敗 | 端末の詳細画面の値（CPU 15.8%、メモリ 1415 MB、TPS 19.9、2/20 人）が 12 秒間変化せず、API の値（0）と一致しない。ただし確認時点でバックエンドのランタイム状態が不整合だった可能性があり、再試験が必要 |

### 発見された問題（追加）

A. **アプリ: 数値入力が全角になる**: 日本語 IME で `max-players` に「１２」と入力され、そのまま保存される。
B. **バックエンド: 数値の検証なし**: 全角数字を受け付けて保存する。数値型のバリデーションが必要。
C. **バックエンド: 再起動後にランタイム状態が消える**: 保存上は `running` のままだが、コマンド送信で「server is not running」となる。起動時にランタイム状態を復元するか、保存状態を補正する必要がある。
D. **アプリ: コマンド失敗が無表示**: 上記 C の状態で送信しても、アプリは出力を表示せず、エラーも出さなかった。
E. **バックエンド: `PUT /config` が部分更新でなく全置換**: `max-players` だけ送信したところ `envVars` 等が空になった。
F. **先の問題 1（PasswordHash の非保存）**: 再起動のたびにデモユーザーのログインが失敗する。今回も `state.json` から `usr_demo` を除去して回避した。

### 残課題
- B3 アプリ表示の再試験（ランタイムが正常に動いているサーバーで、端末の数値と API を同時刻に比較）
- B2 ホワイトリストの確認
- 問題 A〜F の修正

## 9. B3 再試験（新規サーバー）

- 対象: `srv_ff93bab1`（端末の作成ウィザードで「作成して起動」、稼働中を API で確認）
- 方法: 4 回、約 3 秒間隔で、端末の詳細画面の数値（TPS・プレイヤー・メモリ・CPU）と API `/servers/{id}/metrics` の `current` を同時刻付近で取得して比較

| 回 | 端末 CPU / メモリ / TPS / プレイヤー | API CPU / メモリ / TPS / プレイヤー |
| --- | --- | --- |
| 1 | 22.0% / 1663 MB / 20.0 / 3 | 22.02% / 1663.25 MB / 19.98 / 3 |
| 2 | 25.0% / 1739 MB / 20.0 / 3 | 25.04% / 1739.38 MB / 19.96 / 3 |
| 3 | 27.0% / 1800 MB / 20.0 / 3 | 27.03% / 1800.33 MB / 19.97 / 3 |
| 4 | 22.7% / 1822 MB / 19.9 / 3 | 22.70% / 1822.70 MB / 19.95 / 3 |

判定: **成功**。端末の表示は API と一致し、3 秒周期の API 更新に合わせて値が変化した。

注記: 前回（セクション 8）の失敗は、バックエンド再起動によりランタイム状態が不整合になった後の測定であり、アプリの表示不具合ではなかった。ただしバックエンド側の問題 C（再起動後のランタイム状態の消失）は残っている。

### 後処理
- 試験用サーバー `srv_ff93bab1` を端末から停止・削除（API で 404 を確認）。
- 端末上に残るサーバーはサンプル 3 台のみ（Factory MegaBase、Survival SMP、Palworld Friends）。

## 10. 修正後の再試験（通知権限 C4/C6/C8、LAN 接続）

対象ビルド: ブランチ `fix/notification-permission`（`91c5c69`）の debug APK、Java 17（Temurin 17.0.21.1）でビルド。実機: motorola edge 40 neo（Android 15）。バックエンドに接続できなかったため、アプリは「デモモードで開く」から「端末サーバー」タブを使用（LAN ルーム）。

### 通知権限（初期状態: `POST_NOTIFICATIONS` 未許可）

| ID | 判定 | 根拠・備考 |
| --- | --- | --- |
| 権限バナー | 成功 | 未許可の間、端末サーバー画面に「通知が許可されていません」と「通知を許可」ボタンを表示 |
| C8 許可ダイアログ | 成功（バナー経由） | 「通知を許可」で "Allow GameForge to send you notifications?" が表示された（`c8-permission-dialog-after-fix.png`）。初回のサーバー開始時の要求そのものは、アプリデータを初期化できず未再試験（下記） |
| 拒否（1 回目） | 成功 | 「Don't allow」後もバナーは「通知を許可」のまま残り、再要求できる |
| 永久拒否（2 回目） | 成功 | 2 回目の拒否後、文言が「設定から通知を許可してください」に変わり、ボタンが「通知設定を開く」になる |
| 設定画面への誘導 | 成功 | 「通知設定を開く」でアプリの通知設定画面（`AppNotificationSettingsActivity`）が開いた（`c8-notification-settings-after-fix.png`） |
| 許可後のバナー | 成功 | 設定で通知をオン → アプリに戻ると `granted=true` となりバナーが消えた |
| C4 通知表示 | 成功 | LAN ルーム開始で「GameForge LANルーム稼働中」（ルーム名・アドレス・コード）が通知シェードに表示。`isForeground=true`、ID 41001 の通知が登録された |
| C6 通知タップで復帰 | 成功 | ホームに戻した状態で通知をタップすると `MainActivity` が前面に復帰 |
| 停止後の通知 | 成功 | ルーム停止で通知が消え、フォアグラウンドサービスも停止 |

未確認:
- 「初回のサーバー開始時に許可ダイアログが出る」経路。確認のためアプリデータ消去（`pm clear`）を試みたが、実行が許可されなかったため未実施。ダイアログの表示自体は上記のバナー経由で確認済み。
- 通知を拒否した状態での稼働中通知の非表示（再現には初期状態への戻しが必要）。

### LAN 接続の切り分け

| 経路 | 結果 |
| --- | --- |
| PC（192.168.11.25、有線）→ 端末（192.168.11.29、Wi-Fi）ping | 3/3 到達（RTT 69〜117 ms） |
| 端末 → PC ping | 3/3 到達（RTT 3〜14 ms） |
| 端末 → PC `192.168.11.25:8080`（バックエンド `/api/v1/health`） | HTTP 200 |
| PC → 端末 LAN ルーム `192.168.11.29:19135`（TCP） | 接続成功、HTTP 応答あり（`/` は 404、サーバーは応答） |

判定: 現在はどの方向も到達でき、ルーターのクライアント分離は発生していない（有線 PC と Wi-Fi 端末の双方向で到達）。アプリ・サーバーの問題でもない。

セクション 7 の LAN 接続失敗の原因として最も可能性が高いのは、Fedora の firewalld（public ゾーン）が 8080/tcp を遮断していたことで、現在は 8080/tcp が開いている。このルールは `--permanent` 未実施のため、`firewall-cmd --reload` や再起動で失われる。また、起動直後のアプリが「Connection refused」を表示したのは、保存済みの URL が `127.0.0.1:8080` で `adb reverse` が無効だった場合と整合する（今回の起動時の挙動）。

### 追加の修正（コマンド失敗の無表示、問題 D）

ブランチ `fix/command-failure-display`（未コミット）。コンソールからのコマンド送信が失敗した場合に、失敗が一時的なスナックバーのみで、コンソールにコマンドも原因も残らず、入力したコマンドも消えていた。失敗したコマンドと原因（HTTP ステータス = 終了コード相当、サーバーのエラー文 = stderr 相当）をコンソールに「コマンド失敗: …」として残し、入力欄にコマンドを戻すようにした。Windows ローカルプロセスへの送信失敗もログに出す。
