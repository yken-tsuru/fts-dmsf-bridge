# ANTIGRAVITY.md — `fts-dmsf-bridge` プロジェクト定義

## 1. プロジェクト概要・目的

- **プロジェクト名**: `fts-dmsf-bridge`（Redmine プラグイン ID: `fts_dmsf_bridge`）
- **目的**: Redmine の全文検索プラグイン（`full_text_search` / PGroonga バックエンド）と文書管理プラグイン（`redmine_dmsf`）を連携させ、DMSF 内のドキュメント（ファイル本文・メタデータ・フォルダ）を Redmine の通常検索画面からチケットや Wiki とあわせて横断検索できるようにする。
- **配置先**: `/home/nebula/redmine-test/fts-dmsf-bridge`

## 2. ターゲットユーザー・利用シーン

- **ターゲット**: Redmine を利用するプロジェクトメンバー（一般ユーザー・管理者）
- **利用シーン**:
  - 通常の Redmine 検索画面からキーワード検索を行い、チケット・Wiki 等とあわせて DMSF に格納されたドキュメント（PDF / Office 文書 / テキスト等）を横断検索する。
  - 検索結果には、ログインユーザーが閲覧権限を持つプロジェクト・文書のみが表示される。

## 3. 前提環境・連携対象

| 項目 | 仕様・対象 |
| :--- | :--- |
| Redmine | `Redmine 6.1.x`（Rails 7.2 / Ruby 3.4 / Zeitwerk / Propshaft） |
| データベース / 検索エンジン | `PostgreSQL 16` + **PGroonga**（日本語全文検索拡張） |
| 全文検索プラグイン | [`clear-code/redmine_full_text_search`](https://github.com/clear-code/redmine_full_text_search)（プラグイン ID: `full_text_search`） |
| 文書管理プラグイン | `redmine_dmsf`（Redmine 6.1 対応版：v5.x 系 / `picman/redmine_dmsf` 等） |
| 本文テキスト抽出 | `full_text_search` 標準のテキスト抽出機構（ChupaText 等）を活用 |
| テスト環境 | `/home/nebula/redmine-test/test-env` |

## 4. 機能要件

### 4.1 検索対象データ

1. **DMSF ファイル（最新リビジョンのみ）**
   - 対象項目：ファイル名、タイトル、説明、リビジョンコメント、ファイル本文（テキスト系・PDF・Office 文書等）
   - 過去リビジョンおよびゴミ箱（論理削除済み）ファイルは検索対象外とする。
2. **DMSF フォルダ**
   - 対象項目：フォルダタイトル、説明
   - ゴミ箱（論理削除済み）フォルダは検索対象外とする。

### 4.2 検索・表示・権限制御

- Redmine 標準検索画面（`full_text_search` による検索 UI）の検索対象種別として DMSF ファイル／フォルダを選択・横断検索できること。
- 検索結果にはタイトル・抜粋（スニペット）・更新日時等を表示し、対象ファイル／フォルダ画面へ遷移できること。
- 権限制御：
  - Redmine のプロジェクト閲覧権限および DMSF の権限（`view_dmsf_files`, `view_dmsf_folders`、DMSF モジュール有効化状態）を厳密に反映し、閲覧権限のないユーザーにはヒットさせないこと。

### 4.3 インデックス同期

- **自動同期（リアルタイム／非同期）**：
  - DMSF ファイル・リビジョン・フォルダの作成、更新、リビジョン追加、移動（プロジェクト・フォルダ変更）、論理削除・復元・物理削除時に `after_commit` 等を通じて FTS インデックス（PGroonga ターゲット）へ自動反映する。
- **一括同期**：
  - 既存の DMSF データを `full_text_search:synchronize`（または専用 rake タスク）で一括再インデックスできること。

## 5. 非機能要件・設計方針

- **非侵襲なブリッジ設計**：`full_text_search` や `redmine_dmsf` 本体のソースコードは直接改変せず、`fts_dmsf_bridge` プラグイン単体で連携を実現する。
- **依存プラグインの安全ガード**：`full_text_search` または `redmine_dmsf` が未導入・ロード前であっても起動エラーを起こさないガード処理を入れる。
- **規約準拠**：
  - ワークスペーススキル（`redmine-development` / `ruby-development` / `redmine-test-env`）に従う。
  - `# frozen_string_literal: true`、Zeitwerk 準拠（`require_dependency` 禁止）、日本語コメント、国際化（`config/locales/ja.yml` / `en.yml`）を整備する。
  - フォルダ・ファイル一覧を `FILE_MAP.md` として管理する。

## 6. テスト環境（`test-env`）拡張・検証計画

### 6.1 テスト環境の準備

- `test-env` の既存構成をベースに、以下を組み合わせた検証環境を構築する：
  - PostgreSQL 16 + PGroonga（例：`groonga/pgroonga` イメージ）
  - `full_text_search` プラグイン（およびテキスト抽出用 ChupaText サーバー／ツール）
  - `redmine_dmsf` プラグイン（Redmine 6.1 対応版）
  - `fts_dmsf_bridge`（開発対象プラグインをマウント）

### 6.2 検証観点

1. **構文・単体テスト**：`ruby -wc` 構文チェック、マッパー／権限／抽出ロジックの単体テスト
2. **結合テスト（`test-env` 上）**：
   - `full_text_search` + `redmine_dmsf` + `fts_dmsf_bridge` の正常起動・マイグレーション・日本語検索確認
   - DMSF に登録した日本語テキスト・PDF・Office ファイルの本文・ファイル名・フォルダ名が横断検索でヒットすること
   - 新規リビジョン追加時に最新リビジョンのみ検索対象になること
   - 削除（ゴミ箱移動・完全削除）後にヒットしなくなること
   - 非公開プロジェクト等で権限のない `user001` からはヒットせず、権限のある `systemadmin` やメンバーからはヒットすること
   - 一括再インデックス（`synchronize`）で既存データが正しく登録されること
