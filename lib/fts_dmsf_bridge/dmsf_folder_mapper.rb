# frozen_string_literal: true

module FtsDmsfBridge
  # DmsfFolder と FullTextSearch::Target を相互マッピングするマッパー
  class DmsfFolderMapper < FullTextSearch::Mapper
    class << self
      def redmine_mapper_class
        RedmineMapper
      end

      def fts_mapper_class
        FtsMapper
      end
    end

    # Redmine の DmsfFolder -> FullTextSearch::Target 変換マッパー
    class RedmineMapper < FullTextSearch::RedmineMapper
      class << self
        # 未インデックスの有効な DmsfFolder（論理削除済みを除外）を返す
        def not_mapped(redmine_class, options = {})
          super(redmine_class, options).where(deleted: DmsfFolder::STATUS_ACTIVE)
        end
      end

      def destroy_fts_target
        super
        FtsDmsfBridge.flush_pgroonga_cache!
      end

      def upsert_fts_target(_options = {})
        # 論理削除済み・アーカイブ済みプロジェクトのフォルダはインデックスから除外
        if @record.deleted? || @record.project.nil? || @record.project.archived?
          destroy_fts_target
          return
        end

        retried = false
        begin
          fts_target = find_fts_target
          fts_target.source_id = @record.id
          fts_target.source_type_id = FullTextSearch::Type[DmsfFolder].id
          fts_target.project_id = @record.project_id
          fts_target.title = @record.title.to_s
          fts_target.content = normalize_text(@record.description.to_s)
          fts_target.last_modified_at = @record.updated_at || Time.current
          fts_target.registered_at = @record.created_at || Time.current
          fts_target.tag_ids = @record.user_id.present? ? [FullTextSearch::Tag.user(@record.user_id).id] : []
          fts_target.save!
        rescue ActiveRecord::RecordNotUnique
          raise if retried

          retried = true
          retry
        end
      end
    end

    # FullTextSearch::Target -> 検索結果表示用マッパー
    class FtsMapper < FullTextSearch::FtsMapper
      class << self
        # 物理削除・アーカイブ済みに加え、論理削除済みフォルダも孤立ターゲットとして掃除対象に含める
        def orphan(redmine_class, _options = {})
          targets = FullTextSearch::Target
                    .where(source_type_id: FullTextSearch::Type[redmine_class].id)
                    .joins(<<~SQL)
                      LEFT OUTER JOIN #{redmine_class.table_name}
                        ON #{redmine_class.table_name}.id = #{FullTextSearch::Target.table_name}.source_id
                    SQL

          archived_projects = Project.where(status: Project::STATUS_ARCHIVED)
          archived_sources = redmine_class.joins(:project).where(projects: { id: archived_projects })

          no_source_targets = targets.where(redmine_class.table_name => { id: nil })
          archived_source_targets = targets.where(redmine_class.table_name => { id: archived_sources })
          deleted_targets = targets.where(redmine_class.table_name => { deleted: DmsfFolder::STATUS_DELETED })

          no_source_targets
            .or(archived_source_targets)
            .or(deleted_targets)
        end

        # updated_at が fts_targets.last_modified_at より新しいフォルダを抽出
        def outdated(redmine_class, _options = {})
          folder_table = redmine_class.table_name
          target_table = FullTextSearch::Target.table_name

          FullTextSearch::Target
            .where(source_type_id: FullTextSearch::Type[redmine_class].id)
            .joins(<<~SQL)
              JOIN #{folder_table}
                ON #{folder_table}.id = #{target_table}.source_id
               AND #{folder_table}.deleted = #{DmsfFolder::STATUS_ACTIVE}
            SQL
            .where("#{target_table}.last_modified_at < #{folder_table}.updated_at")
        end
      end

      def type
        'dmsf-folder'
      end

      def url
        {
          controller: 'dmsf',
          action: 'show',
          id: @record.project_id,
          folder_id: @record.source_id
        }
      end
    end
  end
end
