# frozen_string_literal: true

namespace :fts_dmsf_bridge do
  desc 'DMSF ファイル・フォルダのみを対象に FTS インデックスを一括再同期する'
  task synchronize: :environment do
    unless FtsDmsfBridge.dependencies_ready?
      abort '[fts_dmsf_bridge] full_text_search または redmine_dmsf が有効ではありません。'
    end

    project_id = ENV['PROJECT'].presence
    project = project_id ? Project.find(project_id) : nil
    extract_text = (ENV['EXTRACT_TEXT'].presence || 'immediate').to_sym

    puts '=== DMSF FTS 一括同期を開始します ==='

    [
      [DmsfFolder, FtsDmsfBridge::DmsfFolderMapper],
      [DmsfFile, FtsDmsfBridge::DmsfFileMapper]
    ].each do |model_class, mapper_class|
      # 孤立ターゲット（削除済み・アーカイブ済み）を掃除
      orphan_count = 0
      mapper_class.orphan_fts_targets.find_each do |target|
        target.destroy
        orphan_count += 1
      end

      # 有効レコードを全件アップサート（最新状態で再構築）
      scope = model_class.where(deleted: model_class::STATUS_ACTIVE)
      scope = scope.where(project_id: project.id) if project
      synced_count = 0
      scope.find_each do |record|
        mapper_class.redmine_mapper(record).upsert_fts_target(extract_text: extract_text)
        synced_count += 1
      end

      puts "[OK] #{model_class.name}: 同期=#{synced_count}件, 孤立削除=#{orphan_count}件"
    end

    FtsDmsfBridge.flush_pgroonga_cache!
    puts '=== DMSF FTS 一括同期が完了しました ==='
  end
end
