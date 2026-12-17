# fts-dmsf-bridge（Redmine プラグイン）

Redmine の全文検索プラグイン（[`full_text_search`](https://github.com/clear-code/redmine_full_text_search) / **PGroonga** バックエンド）と、文書管理プラグイン（`redmine_dmsf`）を連携させるブリッジプラグインです。

既存プラグイン本体のコードには一切手を加えず、Redmine の通常検索画面から DMSF のファイル本文（テキスト・PDF・Office 文書等）・メタデータ・フォルダをチケットや Wiki と横断検索できるようにします。

## 主な機能

- **DMSF ファイル全文検索（最新リビジョンのみ）**
  - ファイル名・タイトル・説明・コメント・ファイル本文（`full_text_search` の ChupaText 連携でテキスト / PDF / Office 文書を抽出）を検索対象化
  - リビジョン追加時は最新リビジョンのみへ自動差し替え、過去リビジョンは対象外
  - 拡張子タグ・作成者タグによるドリルダウン絞り込みに対応
- **DMSF フォルダ検索**
  - フォルダタイトル・説明を検索対象化
- **厳密な権限制御**
  - プロジェクト閲覧権限・DMSF モジュール権限（`view_dmsf_files`, `view_dmsf_folders`）
  - DMSF 固有の**個別フォルダ権限（`DmsfFolderPermission`）**（ロール・ユーザー・グループ指定および親フォルダからの継承）と**システムフォルダ制約**を PGroonga クエリ段で除外
- **自動同期 ＆ 一括同期**
  - 作成・更新・リビジョン追加・移動・論理削除（ゴミ箱移動）・復元・物理削除に自動追従（削除時は PGroonga のクエリキャッシュも自動フラッシュ）
  - `rake full_text_search:synchronize` および専用タスク `rake fts_dmsf_bridge:synchronize` による一括再インデックスに対応
- **安全ガード**
  - `full_text_search` や `redmine_dmsf` が未導入、または初回 `db:migrate` 前の環境でも起動エラーにならない設計

## 動作要件

- Redmine 6.1.x（Rails 7.2 / Ruby 3.4 / Zeitwerk）
- PostgreSQL 16 + PGroonga
- `full_text_search`（確認済み: `v2.0.3`）+ ChupaText（PDF / Office 本文抽出用）
- `redmine_dmsf`（確認済み: `v4.2.4`）

## インストール・セットアップ手順

1. 本ディレクトリを Redmine の `plugins/fts_dmsf_bridge` に配置（またはコンテナへマウント）する。
2. `full_text_search` のプラグイン設定で ChupaText サーバー URL（例: `http://chupa-text:3000/extraction.json`）を設定する。
3. Redmine を再起動する（本プラグイン固有の DB マイグレーションは不要）。
4. 既存の DMSF データを一括登録する場合：
   ```bash
   # FTS 全体の一括同期（DMSF を含む）
   bundle exec rake full_text_search:synchronize RAILS_ENV=production

   # DMSF のみを対象とした高速一括同期
   bundle exec rake fts_dmsf_bridge:synchronize RAILS_ENV=production
   ```

## `test-env` での検証方法

```bash
# PGroonga + ChupaText + 依存プラグイン込みテスト環境の起動
docker compose -f /home/nebula/redmine-test/test-env/docker-compose.fts-dmsf.yml up -d

# 単体テスト（Minitest）
docker compose -f /home/nebula/redmine-test/test-env/docker-compose.fts-dmsf.yml exec -T redmine \
  ruby -e 'ARGV.each { |f| require f }' \
  /usr/src/redmine/plugins/fts_dmsf_bridge/test/unit/permission_checker_test.rb \
  /usr/src/redmine/plugins/fts_dmsf_bridge/test/unit/dmsf_mapper_logic_test.rb

# 実機エンドツーエンド結合検証（PDF/DOCX抽出・権限・リビジョン・論理削除・一括同期）
# ※ /usr/src/redmine/files 配下の所有者崩れを防ぐため -u redmine で実行する
docker compose -f /home/nebula/redmine-test/test-env/docker-compose.fts-dmsf.yml exec -T -u redmine \
  -e RAILS_ENV=production redmine bundle exec rails runner \
  /usr/src/redmine/plugins/fts_dmsf_bridge/test/integration/verify_fts_dmsf_bridge.rb
```
