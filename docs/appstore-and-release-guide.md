# Android GitHub Releases 配布・iOS App Store 公開ガイド

GameForge の **Android（GitHub Releases 経由の APK 直接配布）**、**Windows（ZIP 配布）**、および **iOS（TestFlight / App Store 公開）** の手順まとめです。

---

## 1. Android ユーザー向けダウンロード・インストール手順

1. [GitHub Releases 最新版ページ](https://github.com/Koan0717/ios-game-server-app/releases/latest) を開きます。
2. **Assets** から以下のいずれかをダウンロードします。
   - **`GameForge-vX.Y.Z-android-arm64-v8a.apk`**（推奨：通常の最新スマホ向け・ファイルサイズ軽量）
   - **`GameForge-vX.Y.Z-android-universal.apk`**（古い端末・エミュレータ含む全 CPU 対応）
3. ダウンロードした `.apk` をタップして開きます。
4. 初回のみ「この提供元のアプリを許可」（不明なアプリのインストール許可）を求められたらオンにしてインストールを続行します。
5. （任意）ダウンロードファイルの整合性は同梱の `SHA256SUMS.txt` で検証できます。

> **注意**: GitHub Secrets にリリース用キーストアが未設定の状態で作成されたリリースは、デバッグ署名でフォールバックビルドされます。上書きアップデートでエラーが出る場合は、旧版をアンインストールしてからインストールしてください。本番配布では下記「2. Android 本番署名キー設定」を済ませることを強く推奨します。

---

## 2. Android 本番署名キーストア & GitHub Secrets 設定（開発者向け）

リリースごとに同じ署名鍵を使うことで、ユーザーがデータを消さずに上書きアップデートできます。

### 2.1 アップロード用キーストアの作成（手元で 1 回のみ）

```bash
keytool -genkey -v -keystore upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

> `upload-keystore.jks` は絶対に Git リポジトリにコミットしないでください（`mobile/android/.gitignore` で除外済みです）。紛失すると同じパッケージ名 `dev.koan0717.gameforge_app` で更新できなくなります。

### 2.2 Base64 文字列の生成

- **macOS / Linux**:
  ```bash
  base64 -w 0 upload-keystore.jks   # macOS の場合は base64 -i upload-keystore.jks | tr -d '\n'
  ```
- **Windows (PowerShell)**:
  ```powershell
  [Convert]::ToBase64String([IO.File]::ReadAllBytes("upload-keystore.jks"))
  ```

### 2.3 GitHub Secrets の登録

GitHub リポジトリの **Settings → Secrets and variables → Actions → New repository secret** で以下 4 つを登録します。

| Secret 名 | 値 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | 2.2 で生成した Base64 文字列 |
| `ANDROID_KEYSTORE_PASSWORD` | キーストアのパスワード |
| `ANDROID_KEY_ALIAS` | `upload`（作成時の `-alias`） |
| `ANDROID_KEY_PASSWORD` | 鍵のパスワード |

設定済みの場合、`release.yml` が自動的に本番署名で APK を生成し、リリースノートに「リリース署名済み」と表示されます。

### 2.4 ローカルで署名付き APK をビルドする場合

`mobile/android/key.properties` を作成（Git 除外済み）して `flutter build apk --release` を実行します。

```properties
storePassword=YOUR_STORE_PASSWORD
keyPassword=YOUR_KEY_PASSWORD
keyAlias=upload
storeFile=upload-keystore.jks
```

---

## 3. 新しいバージョンをリリースする方法（Android / Windows 同時配布）

1. 必要に応じて `mobile/pubspec.yaml` の `version: 1.0.0+1` を更新し、`main` ブランチへコミット・プッシュします。
2. タグを切ってプッシュすると、`.github/workflows/release.yml` が自動起動します。

```bash
git tag v1.0.1
git push origin v1.0.1
```

ワークフローでは以下を自動実行します。
- Android: `flutter analyze` / `flutter test` / ユニバーサル APK・`arm64-v8a` APK ビルド
- Windows: `./scripts/build-windows.ps1` で Go ネイティブランタイム同梱 `x64` ZIP ビルド
- iOS: `--release --no-codesign` ビルドと `Runner.app/PrivacyInfo.xcprivacy` 同梱確認
- GitHub Releases に APK 2 種 + Windows ZIP + `SHA256SUMS.txt` を公開

GitHub の Actions タブから **`Release` → `Run workflow`** を手動実行することもできます（タグ名指定）。

---

## 4. iOS App Store / TestFlight 公開準備チェックリスト

本リポジトリでは以下の App Store 審査・提出必須ファイルをすでに整備済みです。

- **Bundle ID**: `dev.koan0717.gameforgeApp`
- **表示名**: `GameForge`
- **対応 iOS バージョン**: iOS 15.0 以上
- **アプリアイコン**: `mobile/ios/Runner/Assets.xcassets/AppIcon.appiconset/`（全 15 サイズ、透過チャンネルなし RGB 形式）
- **プライバシーマニフェスト**: `mobile/ios/Runner/PrivacyInfo.xcprivacy`（`Runner.app` に同梱済み）
  - `NSPrivacyTracking = false`
  - `NSPrivacyAccessedAPICategoryUserDefaults` (`CA92.1`)
  - `NSPrivacyAccessedAPICategoryDiskSpace` (`E174.1` — `AppDelegate.swift` の容量計測用)
  - `NSPrivacyAccessedAPICategoryFileTimestamp` (`C617.1`)
- **輸出コンプライアンス宣言**: `Info.plist` に `ITSAppUsesNonExemptEncryption = false` を追加済み
- **ローカルネットワーク説明文**: `NSLocalNetworkUsageDescription` および `NSBonjourServices` 設定済み
- **ExportOptions テンプレート**: `mobile/ios/ExportOptions.plist.template`

### 4.1 公開前に必要なもの（Apple Developer Program 契約後）

1. **Apple Developer Program**（年間 $99）への加入。
2. **App Store Connect** で新規アプリを作成。
   - Bundle ID: `dev.koan0717.gameforgeApp`
   - プライマリカテゴリ: ユーティリティ / 開発ツール
3. **審査用メモ（App Review Information）**
   - デモアカウント（デモモードでサーバー不要の動作確認が可能）：
     - メール: `demo@gameforge.app`
     - パスワード: `demo1234`
   - 「ログイン画面の『デモモードで今すぐ試す（サーバー不要）』ボタンから、外部サーバーなしで全機能を確認できます」と明記すると審査がスムーズです。
4. **プライバシーポリシー URL** と **スクリーンショット**（6.7 インチ / 6.5 インチ等）を登録。
5. **配布証明書 & プロビジョニングプロファイル**
   - Distribution Certificate (`.p12`) と App Store Provisioning Profile (`.mobileprovision`) を作成。
   - App Store Connect API キー (`.p8`、`Key ID`、`Issuer ID`) を発行。

### 4.2 GitHub Actions から TestFlight へ自動アップロードする手順

GitHub Secrets に以下 7 つを登録し、Actions タブから **`iOS App Store / TestFlight` → `Run workflow`** を実行します。

| Secret 名 | 値 |
| --- | --- |
| `APPLE_TEAM_ID` | Apple Developer Team ID（10 桁） |
| `IOS_DIST_CERT_P12_BASE64` | 配布証明書 `.p12` の Base64 文字列 |
| `IOS_DIST_CERT_PASSWORD` | `.p12` のパスワード |
| `IOS_PROVISION_PROFILE_BASE64` | App Store 用 `.mobileprovision` の Base64 文字列 |
| `ASC_API_KEY_ID` | App Store Connect API Key ID |
| `ASC_API_ISSUER_ID` | App Store Connect API Issuer ID |
| `ASC_API_KEY_P8_BASE64` | `AuthKey_XXXX.p8` の Base64 文字列 |

Secrets 未設定の状態で実行しても失敗はせず、不足している Secret 名がジョブサマリーに表示されます。

### 4.3 Mac（Xcode）から手動で提出する場合

```bash
cd mobile
flutter build ipa --release
open build/ios/archive/Runner.xcarchive
```

Xcode の Organizer から **Distribute App → App Store Connect** を選択してアップロードしてください。
