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
