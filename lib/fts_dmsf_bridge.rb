# frozen_string_literal: true

# full_text_search と redmine_dmsf の連携初期化モジュール
module FtsDmsfBridge
  class << self
    # 依存プラグインの存在と DB 準備状況を安全に確認したうえで、パッチ適用・マッパー登録を冪等に実行する
    def setup!
      unless database_ready?
        return false
      end

      unless dependencies_ready?
        log_skip_dependencies
        return false
      end

      apply_fts_patches!
      register_mappers!
      attach_callbacks!
      true
    end

    # 初回 db:migrate 前など settings テーブル未作成時のクラッシュを防ぐ
    def database_ready?
      ActiveRecord::Base.connection_pool.with_connection do |conn|
        conn.data_source_exists?('settings')
      end
    rescue StandardError
      false
    end

    # 連携に必要なプラグインとクラスが揃っているか確認する
    def dependencies_ready?
      !!(Redmine::Plugin.installed?(:full_text_search) &&
        Redmine::Plugin.installed?(:redmine_dmsf) &&
        defined?(FullTextSearch::Type) &&
        defined?(FullTextSearch::Target) &&
        defined?(FullTextSearch::Request) &&
        defined?(FullTextSearch::Searcher) &&
        defined?(DmsfFile) &&
        defined?(DmsfFileRevision) &&
        defined?(DmsfFolder))
    end

    # PGroonga 環境で DELETE 直後に Groonga のクエリキャッシュに古い結果が残るのを防ぐ
    def flush_pgroonga_cache!
      return unless ActiveRecord::Base.connection_db_config.adapter == 'postgresql'

      conn = ActiveRecord::Base.connection
      raw = conn.select_value("SELECT pgroonga_command('cache_limit')")
      parsed = JSON.parse(raw.to_s)
      current_max = parsed[1].to_i
      return if current_max <= 0

      conn.select_value("SELECT pgroonga_command('cache_limit', ARRAY['max', '0'])")
      conn.select_value(
        ActiveRecord::Base.sanitize_sql_array(
          ["SELECT pgroonga_command('cache_limit', ARRAY['max', ?])", current_max.to_s]
        )
      )
    rescue StandardError => e
      Rails.logger.debug { "[fts_dmsf_bridge] PGroonga キャッシュフラッシュをスキップ: #{e.message}" }
    end

    private

    def apply_fts_patches!
      unless FullTextSearch::Type.singleton_class.included_modules.include?(Patches::FtsTypePatch)
        FullTextSearch::Type.singleton_class.prepend(Patches::FtsTypePatch)
      end

      unless FullTextSearch::Target.respond_to?(:dmsf_files)
        FullTextSearch::Target.scope :dmsf_files, -> { where(source_type_id: FullTextSearch::Type.dmsf_file.id) }
      end
      unless FullTextSearch::Target.respond_to?(:dmsf_folders)
        FullTextSearch::Target.scope :dmsf_folders, -> { where(source_type_id: FullTextSearch::Type.dmsf_folder.id) }
      end

      unless FullTextSearch::Request.included_modules.include?(Patches::FtsRequestPatch)
        FullTextSearch::Request.include(Patches::FtsRequestPatch)
      end

      unless FullTextSearch::Searcher.included_modules.include?(Patches::FtsSearcherPatch)
        FullTextSearch::Searcher.prepend(Patches::FtsSearcherPatch)
      end
    end

    def register_mappers!
      resolver = FullTextSearch.resolver
      resolver.register(DmsfFile, DmsfFileMapper) unless resolver.resolve(DmsfFile) == DmsfFileMapper
      resolver.register(DmsfFolder, DmsfFolderMapper) unless resolver.resolve(DmsfFolder) == DmsfFolderMapper
    end

    def attach_callbacks!
      unless DmsfFile.method_defined?(:to_fts_target)
        DmsfFileMapper.attach(DmsfFile)
      end

      unless DmsfFolder.method_defined?(:to_fts_target)
        DmsfFolderMapper.attach(DmsfFolder)
      end

      unless DmsfFileRevision.included_modules.include?(Patches::DmsfFileRevisionPatch)
        DmsfFileRevision.include(Patches::DmsfFileRevisionPatch)
      end
    end

    def log_skip_dependencies
      return if @logged_missing_dependencies

      @logged_missing_dependencies = true
      Rails.logger.warn(
        '[fts_dmsf_bridge] full_text_search または redmine_dmsf が未導入のため連携をスキップしました'
      )
    end
  end
end
