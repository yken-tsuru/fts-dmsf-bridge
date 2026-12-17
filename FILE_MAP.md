# fts-dmsf-bridge ファイルマップ

`fts-dmsf-bridge` プロジェクトのフォルダ・ファイル構成と機能概要の一覧です。

| パス | 機能概要 |
| :--- | :--- |
| `ANTIGRAVITY.md` | 本プロジェクトの目的・要件・検証計画を定義した仕様書 |
| `README.md` | プラグインの機能概要・導入手順・同期コマンド・テスト実行手順 |
| `FILE_MAP.md` | 本ディレクトリの構成と各ファイルの概要をまとめたファイルマップ |
| `init.rb` | Redmine プラグイン登録（`:fts_dmsf_bridge`）と安全な遅延セットアップフック |
| `config/locales/ja.yml` | 日本語ラベル定義 |
| `config/locales/en.yml` | 英語フォールバックラベル定義 |
| `lib/fts_dmsf_bridge.rb` | 依存確認・DB準備チェック・パッチ適用・マッパー登録・PGroongaキャッシュフラッシュ |
| `lib/fts_dmsf_bridge/permission_checker.rb` | DMSF 個別フォルダ権限（ロール/ユーザー/グループ/親継承）とシステムフォルダの閲覧可否判定 |
| `lib/fts_dmsf_bridge/dmsf_file_mapper.rb` | `DmsfFile`（最新リビジョン＋ChupaText本文抽出）と `FullTextSearch::Target` の相互マッパー |
| `lib/fts_dmsf_bridge/dmsf_folder_mapper.rb` | `DmsfFolder` と `FullTextSearch::Target` の相互マッパー |
| `lib/fts_dmsf_bridge/patches/fts_type_patch.rb` | `FullTextSearch::Type` へ `dmsf_file` / `dmsf_folder` 種別を追加するパッチ |
| `lib/fts_dmsf_bridge/patches/fts_request_patch.rb` | `FullTextSearch::Request` の `dmsf_files` / `dmsf_folders` アクセサを補完するパッチ |
| `lib/fts_dmsf_bridge/patches/fts_searcher_patch.rb` | `FullTextSearch::Searcher` に DMSF 個別権限除外と Groonga フィルタ優先順位保護を追加 |
| `lib/fts_dmsf_bridge/patches/dmsf_file_revision_patch.rb` | `DmsfFileRevision` の作成・更新・削除時に親 `DmsfFile` の FTS 再同期を発火するパッチ |
| `lib/tasks/fts_dmsf_bridge.rake` | DMSF ファイル・フォルダのみを一括再同期する rake タスク（`fts_dmsf_bridge:synchronize`） |
| `test/unit/permission_checker_test.rb` | `PermissionChecker` の単体テスト（Minitest） |
| `test/unit/dmsf_mapper_logic_test.rb` | `DmsfFileMapper` のタイトル・メタデータ・MIME 解決ロジック単体テスト（Minitest） |
| `test/integration/verify_fts_dmsf_bridge.rb` | `test-env` 上で PDF/DOCX 抽出・権限・リビジョン・論理削除・一括同期を検証する結合テスト |
