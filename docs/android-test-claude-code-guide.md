# GameForge Android テスト手順書（Claude Code / Android Studio 用）

## 0. この文書について

- 目的: Android Studio 上の Claude Code に GameForge Android 版のビルドとテストを実施させるための手順書
- 対象リポジトリ: sh-sunfaded/ios-game-server-app（Koan0717/ios-game-server-app のフォーク）
- 前提環境: Fedora KDE + Android Studio、Flutter 3.50 以上 / Dart 3.14 以上、Java 17、Android SDK、エミュレータまたは Android 実機
- 実施ブランチ: docs/android-test-guide

## 1. 実施の流れ

1. Phase 0: 環境確認
2. Phase 1: 依存解決・静解析・ユニットテスト
3. Phase 2: APK ビルド
4. Phase 3: インストール・起動確認・ログ収集
5. Phase 4: テストケース実施
6. Phase 5: 報告

前の Phase が成功してから次の Phase に進むこと。失敗した Phase で停止し、原因と対処案を報告すること。

## 2. Phase 0: 環境確認（Fedora KDE 前提）

### 2.1 基本パッケージと KVM

    sudo dnf install java-17-openjdk-devel git curl unzip xz qemu-kvm
    ls -l /dev/kvm
    sudo usermod -aG kvm $USER

- /dev/kvm が無い場合は BIOS/UEFI でインテル VT-x または AMD-V が有効か確認する
- usermod 後は再ログインしてグループを反映する

### 2.2 Android Studio と Flutter SDK

- Android Studio: Flatpak（flathub の com.android.studio）または developer.android.com の tar.gz で導入
- Flutter SDK: dnf には無いので公式サイトから Linux 用を導入し PATH に追加

    curl -LO https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.0-stable.tar.xz
    sudo tar xf flutter_linux_3.50.0-stable.tar.xz -C /opt
    export PATH="$PATH:/opt/flutter/bin"

- バージョンは最新 stable に読み替えること
- Android Studio が Flatpak 等で独自パスにある場合は必要に応じて設定する

    flutter config --android-studio-dir=<Android Studio のインストール先>

### 2.3 Android SDK とエミュレータ

- Android Studio の SDK Manager で Platform、Build-Tools、emulator、system image（x86_64 推奨）を導入
- ライセンス承諾:

    flutter doctor --android-licenses

- AVD が無い場合は AVD Manager で作成

### 2.4 KDE / Wayland と SELinux の注意

- Fedora KDE はデフォルトが Wayland セッション。Android エミュレータは不安定になる場合があるため、エミュレータ使用時は「Plasma (X11)」セッションでログインすることを推奨
- 実機のみでテストする場合は Wayland でも可
- Fedora は SELinux enforcing。adb で権限エラーが出る場合は getenforce を確認し、切り分け時のみ一時的に Permissive にして原因を特定した後元に戻す

### 2.5 動作確認

    flutter --version
    flutter doctor -v
    java -version
    adb devices
    emulator -list-avds
    ls -l /dev/kvm

確認項目:
- Flutter 3.50 以上 / Dart 3.14 以上、Java 17
- adb devices に実機またはエミュレータが device 状態で表示
- エミュレータ使用時は /dev/kvm が存在

## 3. Phase 1: 依存解決・静解析・テスト

mobile ディレクトリに移動して実行:

    cd mobile
    flutter pub get
    flutter analyze
    flutter test

期待結果:
- flutter analyze が issue 無しで完了すること
- flutter test が全件成功すること

注意: 既存テストはユニット・ウィジェットテストのみ。Android ネイティブ機能（フォアグラウンドサービス・ウェイクロック・通知・ファイルピッカー・テレメトリー）は Phase 4 の実機テストで検証する。

## 4. Phase 2: APK ビルド

    flutter build apk --debug
    flutter build apk --release
    flutter build apk --release --split-per-abi

出力先: mobile/build/app/outputs/flutter-apk/

## 5. Phase 3: インストール・起動確認・ログ収集

エミュレータを使用する場合（AVD が存在する場合）:

    emulator -avd <AVD名> &

その後:

    adb devices
    adb install -r mobile/build/app/outputs/flutter-apk/app-debug.apk
    adb shell am start -n dev.koan0717.gameforge_app/.MainActivity
    adb logcat -c
    adb logcat | grep -iE "gameforge|flutter|AndroidRuntime" > gameforge-logcat.txt

確認項目:
- アプリが起動し認証画面が表示されること
- logcat にクラッシュ（AndroidRuntime / FlutterError）が無いこと

## 6. Phase 4: テストケース

判定は 成功 / 失敗 / 未実施 の3値。失敗時は logcat の該当箇所と再現手順を記録すること。

### A. ビルド・配布

| ID | 内容 | 期待結果 | 優先度 |
| --- | --- | --- | --- |
| A1 | SHA256SUMS.txt でリリース APK のハッシュ照合 | 一致 | 高 |
| A2 | arm64-v8a APK を arm64 実機にインストール | 正常にインストール・起動 | 高 |
| A3 | universal APK を x86_64 エミュレータにインストール | 正常にインストール・起動 | 中 |
| A4 | デバッグ署名版から別署名版への上書き更新 | 署名不一致で失敗することを確認 | 高 |
| A5 | flutter analyze / test / build apk --release が通る | エラーなく完了 | 高 |

### B. 基本動作

| ID | 内容 | 期待結果 | 優先度 |
| --- | --- | --- | --- |
| B1 | 起動 → 認証画面 → デモモードログイン | ダッシュボード表示 | 高 |
| B2 | ダッシュボードの KPI・サーバー一覧表示 | サンプルサーバーが表示 | 高 |
| B3 | 作成ウィザードでテンプレートからサーバー作成 | 作成完了・一覧反映 | 高 |
| B4 | サーバー詳細の各タブ（概要/コンソール/設定/バックアップ/チャート/QR） | 各タブが正常に操作できる | 高 |
| B5 | コンソールでコマンド送信とログ表示 | レベル別カラー・履歴・コピーが動作 | 中 |
| B6 | 横画面・小画面・大画面での表示 | レイアウト崩れなし | 中 |

### C. Android 固有機能（実機推奨）

| ID | 内容 | 期待結果 | 優先度 |
| --- | --- | --- | --- |
| C1 | 端末サーバー（LANルーム）開始・チャット・レディ・ゲーム開始・停止 | 全操作が正常に動作 | 高 |
| C2 | Minecraft Java ミニサーバー起動と TCP SLP Ping | status 応答が返る | 高 |
| C3 | Minecraft Bedrock ミニサーバー起動と UDP RakNet Ping | MCPE; で始まる Pong 応答 | 高 |
| C4 | フォアグラウンドサービス開始 | 通知「GameForge 端末サーバー」が表示 | 高 |
| C5 | 背景化・画面 OFF 後もサーバー維持 | WakeLock/WifiLock により稼働継続 | 高 |
| C6 | 通知をタップ | MainActivity に復帰 | 中 |
| C7 | フォアグラウンドサービス停止 | 通知消去・ロック解放 | 高 |
| C8 | Android 13 以上で通知権限ダイアログを許可/拒否 | 両パターンでクラッシュしない | 高 |
| C9 | バッテリー最適化除外設定画面へ遷移 | 設定画面が開く | 中 |
| C10 | デバイステレメトリカード表示 | CPU/温度/バッテリー/RAM/ストレージが表示 | 中 |
| C11 | MOD/BP/RP/works 共有フォルダのファイル一覧・読込・SAF ピッカー | 一覧・読込成功、50MB 超でエラー | 高 |
| C12 | keep-awake スイッチ ON/OFF | 画面消灯防止が反映 | 中 |

補足手順:
- C4〜C7: 「端末サーバー」タブで LANルーム を開始 → 通知表示確認 → ホームボタンで背景化 → 画面 OFF → 復帰 → サービス停止の順に確認する
- C8: 通知権限ダイアログを許可と拒否の両方で試す
- C11: SAF のファイルピッカーで MOD ファイルを選択し、50MB 超のファイルでエラーになることを確認する

### D. ネットワーク・外部接続

| ID | 内容 | 期待結果 | 優先度 |
| --- | --- | --- | --- |
| D1 | LAN 内 HTTP バックエンドへ接続 | cleartext 通信が許可され接続成功 | 高 |
| D2 | playit.gg / Tailscale モニターを登録し疎通確認 | 接続ステータスと応答速度が表示 | 中 |
| D3 | リレートンネル経由の外部 URL・QR 共有 | URL 発行・QR 表示 | 中 |
| D4 | UPnP 自動開放の案内 | 対応機器が無くても案内が表示 | 低 |

### E. 例外・境界

| ID | 内容 | 期待結果 | 優先度 |
| --- | --- | --- | --- |
| E1 | バックエンド未起動時に接続 | エラーが分かる形で表示 | 高 |
| E2 | 不正なログイン・登録バリデーション | 適切に拒否・案内表示 | 中 |
| E3 | 50MB 超のファイルを選択 | FILE_TOO_LARGE エラー | 中 |
| E4 | プロセス kill 後の START_STICKY 復帰 | サービスが再生成されるか確認 | 低 |
| E5 | Android 14 以上で dataSync FGS の長時間稼働 | 制約の挙動を記録 | 低 |

## 7. Phase 5: 報告

以下を報告すること:
- 実施環境（Flutter version、Android API レベル、端末/エミュレータ）
- Phase ごとの成否
- テストケース判定表
- logcat 等の証跡の保存場所
- 残課題と推奨対応

レポートは docs/android-test-report.md に保存する案を提示し、コミットの要否はユーザーに確認すること。

## 8. 注意事項

- リリース APK は本番キーストア未設定時はデバッグ署名でビルドされる。上書きインストールには署名の一致が必要
- usesCleartextTraffic="true": LAN 内の HTTP バックエンド接続は許可される。外部公開時は HTTPS/WSS のみを使用すること
- Android 13 以上: POST_NOTIFICATIONS 権限ダイアログへの対応が必要
- Android 14 以上: dataSync 型フォアグラウンドサービスに実行時間などの制約がある可能性。長時間稼働テストで挙動を記録すること
- PARTIAL_WAKE_LOCK は12時間の安全タイムアウト付き
