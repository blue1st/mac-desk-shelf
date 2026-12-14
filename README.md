<p align="center">
  <img src="Assets/AppIcon.png" width="128" height="128" alt="DeskShelf App Icon">
</p>

<h1 align="center">DeskShelf</h1>

<p align="center">
  <b>macOS デスクトップ上のファイル・フォルダ・アプリをスッキリ整理するネイティブ常駐シェルフアプリ</b>
</p>

<p align="center">
  <a href="https://github.com/blue1st/mac-desk-shelf/releases"><img src="https://img.shields.io/github/v/release/blue1st/mac-desk-shelf?style=flat-square&color=6366f1" alt="Release"></a>
  <a href="https://github.com/blue1st/mac-desk-shelf/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/blue1st/mac-desk-shelf/ci.yml?branch=main&style=flat-square&label=CI" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg?style=flat-square" alt="License"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2013%2B%20(Universal)-lightgrey.svg?style=flat-square" alt="Platform">
  <img src="https://img.shields.io/badge/Swift-5.9%2B-orange.svg?style=flat-square" alt="Swift">
</p>

---

## 📖 概要 (Overview)

**DeskShelf** は、macOS のデスクトップ上に半透明の「シェルフ（棚）」パネルを配置し、散らかりがちなファイル・フォルダ・アプリケーションをカテゴリごとに整理できる軽量なネイティブアプリ（SwiftUI + AppKit）です。

Dock には表示されずメニューバーに常駐し、シェルフはデスクトップレイヤー（デスクトップアイコンの上・通常ウィンドウの下）に固定されるため、普段の作業ウィンドウの邪魔になりません。

---

## ✨ 主な機能 (Features)

- 🗂️ **デスクトップ常駐シェルフ**
  - デスクトップレイヤーに配置され、すべての操作スペース（Spaces）に表示。
  - Dock 非表示のメニューバー常駐アプリ（`LSUIElement`）として軽快に動作。
- 📦 **デスクトップ項目の自動退避 & 復元（Vault 機能）**
  - `~/Desktop` 直下のファイルやフォルダをシェルフへドラッグ＆ドロップすると、専用の隠しフォルダ（`~/.DeskShelfVault`）へ安全に退避し、デスクトップ上からアイコンをスッキリ片付けます。
  - シェルフから外す／シェルフを削除する／メニューバーから一括復元すると、元の `~/Desktop` へ自動で戻ります（同名の項目がすでにある場合は連番リネームで上書きを防止）。
  - デスクトップ以外の場所（`~/Downloads` や `/Applications` など）の項目は元の場所のままショートカット参照として登録されます。
- 🧲 **直感的なレイアウト操作**
  - ヘッダーをドラッグして移動（画面端 12pt でマグネットスナップ）。
  - 下辺・右辺・左右下隅からドラッグで自由にリサイズ。
  - ヘッダーのダブルクリックまたは折りたたみボタンでコンパクトなタイトルバーのみに収納。
  - 個別・一括での「位置・サイズロック」および「全シェルフ一時非表示」に対応。
- 🖥️ **マルチディスプレイ構成ごとの配置記憶 & 自動復元**
  - ディスプレイの組み合わせごとに各シェルフの位置・サイズを自動で記憶。
  - サブディスプレイを外したときは、その画面にあったシェルフをメイン画面内へ自動で一時退避し（1画面時の配置を動かした場合は別レイアウトとして記憶）、サブディスプレイを再接続すると元のディスプレイ・元の位置へ自動で戻ります。
  - スリープ復帰やディスプレイ配置変更にも対応し、メニューバーの「ディスプレイ配置」から手動復元・手動記憶・自動復元の ON/OFF も操作できます。
- 🎨 **豊富なデザインカスタマイズ**
  - 6 種類のテーマカラー（ダークグレー / ミッドナイト / オーシャンブルー / フォレストグリーン / ワインレッド / フロストホワイト）。
  - 背景の不透明度（15%〜95%）とアイコンサイズ（32px〜72px）をシェルフごとに調整可能。
- ⚡ **ログイン時自動起動 & 便利なコンテキストメニュー**
  - メニューバーからワンクリックでログイン時の自動起動（LaunchAgent）を ON/OFF。
  - アイコンのダブルクリックで起動、右クリックから「開く」「Finderで表示」「パスをコピー」「シェルフから外す」を実行可能。
- 🔔 **アップデート自動確認 & 通知**
  - 1 日 1 回（24 時間ごと）自動で GitHub Releases の最新バージョンを確認し、新しいリリースがあれば macOS 通知とメニューバー表示でお知らせします（自動確認の ON/OFF や手動確認にも対応）。
  - 通知やメニューから GitHub Release ページを開くか、`brew upgrade --cask deskshelf` コマンドをワンクリックでコピーできます。

---

## 🚀 インストール方法 (Installation)

### Homebrew Cask（推奨 / Recommended）

```bash
brew tap blue1st/taps
brew install --cask deskshelf
```

アップデートする場合：

```bash
brew upgrade --cask deskshelf
```

### GitHub Releases から直接ダウンロード

[GitHub Releases](https://github.com/blue1st/mac-desk-shelf/releases) から最新の Universal DMG（`DeskShelf_<version>_universal.dmg`、Apple Silicon / Intel 両対応）をダウンロードし、`DeskShelf.app` を `Applications` フォルダへドラッグ＆ドロップしてください。

> [!NOTE]
> **初回起動時の注意 (macOS Gatekeeper)**  
> 本アプリは Apple の公証（Notarization）を受けていません。macOS により起動がブロックされた場合は、以下のコマンドを実行するか、`システム設定 > プライバシーとセキュリティ` から起動を許可してください。
>
> ```bash
> xattr -cr "/Applications/DeskShelf.app"
> ```

> [!TIP]
> **デスクトップ退避機能のアクセス権限**  
> `~/Desktop` の項目を退避・復元する際、macOS からデスクトップフォルダへのアクセス許可ダイアログが表示されることがあります。うまく移動できない場合は `システム設定 > プライバシーとセキュリティ > ファイルおよびフォルダ` で `DeskShelf` にデスクトップフォルダへの権限があるか確認してください。

---

## 💾 データの保存場所とアンインストール (Data & Uninstall)

| 用途 | パス |
| :--- | :--- |
| シェルフ設定・配置データ | `~/Library/Application Support/DeskShelf/shelves.json` |
| デスクトップ項目の退避フォルダ | `~/.DeskShelfVault/` |
| ログイン時自動起動設定（有効時のみ） | `~/Library/LaunchAgents/com.deskshelf.desktop.agent.plist` |

> [!WARNING]
> **アンインストール前の注意**  
> デスクトップから退避中の項目がある場合、アプリを削除する前にメニューバーの **「退避中のデスクトップ項目をすべて戻す」** を実行して `~/Desktop` へ復元してください（`brew uninstall --zap` でもユーザーファイルを保護するため `~/.DeskShelfVault` は自動削除されません）。

---

## 🛠️ 開発・ビルド手順 (Development & Build)

### 前提条件 (Prerequisites)

- macOS 13.0 (Ventura) 以降
- Xcode Command Line Tools (`xcode-select --install`) / Swift 5.9 以降
- Node.js（`release-it` によるリリース作業を行う場合のみ）

### ローカルビルド

```bash
# 現在のアーキテクチャ向けに DeskShelf.app をビルド（中間ファイルは一時ディレクトリ作成後に自動削除）
./build_app.sh

# インクリメンタルビルドキャッシュ (.build/) を保持して高速に再ビルド
./build_app.sh --keep-cache

# Universal Binary (arm64 + x86_64) でビルド
./build_app.sh --universal

# ビルドしたアプリを起動
open DeskShelf.app
```

### DMG インストーラーの作成

```bash
./build_app.sh --universal
./scripts/create-dmg.sh --arch universal
# dist/DeskShelf_<version>_universal.dmg が生成されます
```

### ビルドキャッシュ・成果物のクリーンアップ

```bash
# 削除対象とサイズの確認（削除は行わない）
bash clean.sh --dry-run

# 中間ビルドキャッシュの削除（ユーザー設定 shelves.json は保護されます）
bash clean.sh

# DeskShelf.app・dist/・SwiftPM ユーザーキャッシュも含めて削除
bash clean.sh --all
```

---

## 🚢 リリース & CI/CD 構成 (Release & CI/CD)

### CI（`.github/workflows/ci.yml`）

`main` / `master` への push および Pull Request 時に `macos-latest` ランナーで以下を自動検証します。

- シェルスクリプト構文チェック（`bash -n`）
- `swift build` によるデバッグビルド
- `./build_app.sh --universal` による Universal Binary（`arm64` + `x86_64`）ビルドと `lipo` / `Info.plist` 検証
- `./scripts/create-dmg.sh` による DMG パッケージ生成

### リリースフロー（`release-it` + `.github/workflows/release.yml`）

1. 初回のみツールをインストールします：
   ```bash
   npm install
   ```
2. `release-it` を実行してバージョン更新・タグ作成・GitHub Release 作成を行います：
   ```bash
   # 通常リリース
   npm run release

   # プレリリース（beta）※ Homebrew Tap は更新されません
   npm run release:beta
   ```
3. `v*` タグの push をトリガーに GitHub Actions の `Release` ワークフローが自動起動します：
   - **build-and-release**: `macos-latest` で Universal Binary の `DeskShelf.app` および `DeskShelf_<version>_universal.dmg` をビルドし、GitHub Release にアセットとして添付。
   - **update-tap**: 安定版タグ（ハイフンを含まない `v*`）の場合、`blue1st/homebrew-taps` の `Casks/deskshelf.rb` を SHA256 付きで自動更新して push。

### Homebrew Tap 自動更新に必要な GitHub 設定

`blue1st/homebrew-taps` への自動更新を有効にするため、本リポジトリの **Settings → Secrets and variables → Actions** に以下を設定してください：

- **Variables**: `TAP_APP_ID`（`blue1st/homebrew-taps` 書き込み権限を持つ GitHub App の App ID）
- **Secrets**: `TAP_APP_PRIVATE_KEY`（同 GitHub App の秘密鍵 PEM）

---

## 📄 ライセンス (License)

[MIT License](LICENSE) © 2026 blue1st
