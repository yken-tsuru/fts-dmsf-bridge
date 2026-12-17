# frozen_string_literal: true

# Redmine 全文検索プラグイン（full_text_search / PGroonga）と
# 文書管理プラグイン（redmine_dmsf）を連携させるブリッジプラグイン

Redmine::Plugin.register :fts_dmsf_bridge do
  name 'FTS DMSF Bridge plugin'
  author 'fts-dmsf-bridge'
  description 'full_text_search（PGroonga）と redmine_dmsf を連携させ、DMSF のファイル・フォルダを横断検索可能にします'
  version '0.1.0'
  requires_redmine version_or_higher: '6.0.0'
end

# プラグインはディレクトリ名のアルファベット順で読み込まれるため、
# full_text_search および redmine_dmsf のロード完了後に連携をセットアップする
Rails.application.config.after_initialize do
  FtsDmsfBridge.setup!
end

Rails.application.config.to_prepare do
  FtsDmsfBridge.setup!
end
