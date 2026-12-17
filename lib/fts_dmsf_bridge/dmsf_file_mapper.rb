# frozen_string_literal: true

require 'pathname'

module FtsDmsfBridge
  # DmsfFile と FullTextSearch::Target を相互マッピングするマッパー
  # 最新リビジョンのメタデータおよび ChupaText による抽出本文を検索対象にする
  class DmsfFileMapper < FullTextSearch::Mapper
    class << self
      def redmine_mapper_class
        RedmineMapper
      end

      def fts_mapper_class
        FtsMapper
      end
    end

    # Redmine の DmsfFile -> FullTextSearch::Target 変換マッパー
    class RedmineMapper < FullTextSearch::RedmineMapper
      # 拡張子から MIME タイプを補完するためのフォールバック辞書
      EXTENSION_MIME_TYPES = {
        '.txt' => 'text/plain',
        '.md' => 'text/markdown',
        '.csv' => 'text/csv',
        '.json' => 'application/json',
        '.xml' => 'application/xml',
        '.html' => 'text/html',
        '.htm' => 'text/html',
        '.pdf' => 'application/pdf',
        '.doc' => 'application/msword',
        '.docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        '.xls' => 'application/vnd.ms-excel',
        '.xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        '.ppt' => 'application/vnd.ms-powerpoint',
        '.pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        '.odt' => 'application/vnd.oasis.opendocument.text',
        '.ods' => 'application/vnd.oasis.opendocument.spreadsheet',
        '.odp' => 'application/vnd.oasis.opendocument.presentation'
      }.freeze

      class << self
        # 未インデックスの有効な DmsfFile（論理削除済み・リビジョンなしを除外）を返す
        def not_mapped(redmine_class, options = {})
          active_revision_file_ids = DmsfFileRevision
                                     .where(deleted: DmsfFile::STATUS_ACTIVE)
                                     .select(:dmsf_file_id)

          super(redmine_class, options)
            .where(deleted: DmsfFile::STATUS_ACTIVE)
            .where(id: active_revision_file_ids)
        end

        # 検索用タイトルを組み立てる（ファイル名と異なるリビジョンタイトルがある場合は併記）
        def build_title(filename, revision_title)
          base_name = filename.to_s
          rev_title = revision_title.to_s.strip
          return base_name if rev_title.empty?

          stem = File.basename(base_name, File.extname(base_name))
          normalized_stem = stem.gsub(/_+/, ' ')
          if rev_title == base_name || rev_title == stem || rev_title == normalized_stem
            base_name
          else
            "#{base_name} (#{rev_title})"
          end
        end

        # リビジョン由来のメタデータ本文リストを生成する
        def build_metadata_contents(revision_title, description, comment)
          [revision_title, description, comment]
            .map { |text| text.to_s.strip }
            .reject(&:empty?)
            .uniq
        end

        # ファイル名と登録済み MIME タイプから ChupaText 向けの Content-Type を解決する
        def resolve_content_type(path, content_type)
          ext = File.extname(path.to_s).downcase
          case content_type
          when 'application/x-tar'
            return 'application/gzip' if ext == '.gz'
            return 'application/x-bzip2' if ext == '.bz2'

            content_type
          when nil, '', 'application/octet-stream'
            fallback = EXTENSION_MIME_TYPES[ext]
            return fallback if fallback

            if defined?(Redmine::MimeType)
              Redmine::MimeType.of(path).presence || 'application/octet-stream'
            else
              'application/octet-stream'
            end
          else
            content_type
          end
        end
      end

      def destroy_fts_target
        super
        FtsDmsfBridge.flush_pgroonga_cache!
      end

      def upsert_fts_target(options = {})
        revision = latest_visible_revision

        # 論理削除済み・アーカイブ済みプロジェクト・有効リビジョンなしの場合はインデックスから除外
        if @record.deleted? || @record.project.nil? || @record.project.archived? || revision.nil?
          destroy_fts_target
          return
        end

        fts_target = save_fts_target_with_retry(revision, options)
        extract_content(fts_target, options) unless options[:skip_extract_content]
      end

      def save_fts_target_with_retry(revision, options)
        retried = false
        begin
          fts_target = find_fts_target
          fts_target.source_id = @record.id
          fts_target.source_type_id = FullTextSearch::Type[DmsfFile].id
          fts_target.project_id = @record.project_id
          fts_target.title = self.class.build_title(@record.name, revision.title)
          fts_target.last_modified_at = [revision.updated_at, @record.updated_at].compact.max || Time.current
          fts_target.registered_at = @record.created_at || revision.created_at || Time.current

          metadata_contents = metadata_contents_for(revision)
          unless options[:skip_extract_content]
            fts_target.content = normalize_text(metadata_contents.join("\n"))
          end

          tag_ids = build_tag_ids(revision)
          if options[:skip_extract_content]
            tag_ids.concat((fts_target.tag_ids || []) & FullTextSearch::Tag.text_extraction_ids)
          end
          fts_target.tag_ids = tag_ids.uniq

          prepare_text_extraction(fts_target) unless options[:skip_extract_content]
          fts_target.save!
          fts_target
        rescue ActiveRecord::RecordNotUnique
          # DmsfFile と DmsfFileRevision の連続保存による非同期ジョブ競合時は再取得して1回リトライ
          raise if retried

          retried = true
          retry
        end
      end

      def extract_text
        revision = latest_visible_revision
        return if @record.deleted? || revision.nil?

        fts_target = find_fts_target
        return unless fts_target.persisted?

        disk_path = revision.disk_file
        unless disk_path.present? && File.readable?(disk_path)
          # 物理ファイルが存在しない場合でもメタデータ検索は維持する
          set_extracted_content(fts_target, '', metadata_contents_for(revision))
          fts_target.save!
          return
        end

        path = @record.name
        content_type = self.class.resolve_content_type(path, revision.detect_content_type)
        metadata = [
          ['path', path],
          ['revision_id', revision.id],
          ['content-type', content_type]
        ]

        content = run_text_extractor(fts_target, metadata) do |extractor|
          extractor.extract(Pathname(disk_path), nil, content_type)
        end

        set_extracted_content(fts_target, content, metadata_contents_for(revision))
        fts_target.content = normalize_text(fts_target.content.to_s)
        fts_target.save!
      end

      private

      # キャッシュの影響を避けるため、常に最新の有効リビジョンを DB から取得する
      def latest_visible_revision
        @record.dmsf_file_revisions.visible.first
      end

      def metadata_contents_for(revision)
        self.class.build_metadata_contents(revision.title, revision.description, revision.comment)
      end

      def build_tag_ids(revision)
        tag_ids = []
        tag_ids.concat(extract_tag_ids_from_path(@record.name)) if @record.name.present?
        tag_ids << FullTextSearch::Tag.user(revision.user_id).id if revision.user_id.present?
        tag_ids
      end
    end

    # FullTextSearch::Target -> 検索結果表示用マッパー
    class FtsMapper < FullTextSearch::FtsMapper
      class << self
        # 物理削除・アーカイブ済みに加え、論理削除済み・有効リビジョンなしのターゲットも孤立扱いとする
        def orphan(redmine_class, _options = {})
          targets = FullTextSearch::Target
                    .where(source_type_id: FullTextSearch::Type[redmine_class].id)
                    .joins(<<~SQL)
                      LEFT OUTER JOIN #{redmine_class.table_name}
                        ON #{redmine_class.table_name}.id = #{FullTextSearch::Target.table_name}.source_id
                    SQL

          archived_projects = Project.where(status: Project::STATUS_ARCHIVED)
          archived_sources = redmine_class.joins(:project).where(projects: { id: archived_projects })
          active_revision_file_ids = DmsfFileRevision
                                     .where(deleted: DmsfFile::STATUS_ACTIVE)
                                     .select(:dmsf_file_id)

          no_source_targets = targets.where(redmine_class.table_name => { id: nil })
          archived_source_targets = targets.where(redmine_class.table_name => { id: archived_sources })
          deleted_targets = targets.where(redmine_class.table_name => { deleted: DmsfFile::STATUS_DELETED })
          no_revision_targets = targets.where.not(redmine_class.table_name => { id: active_revision_file_ids })

          no_source_targets
            .or(archived_source_targets)
            .or(deleted_targets)
            .or(no_revision_targets)
        end

        # DmsfFile または最新リビジョンの updated_at が fts_targets.last_modified_at より新しいレコードを抽出
        def outdated(redmine_class, _options = {})
          rev_table = DmsfFileRevision.table_name
          file_table = redmine_class.table_name
          target_table = FullTextSearch::Target.table_name

          FullTextSearch::Target
            .where(source_type_id: FullTextSearch::Type[redmine_class].id)
            .joins(<<~SQL)
              JOIN #{file_table}
                ON #{file_table}.id = #{target_table}.source_id
               AND #{file_table}.deleted = #{DmsfFile::STATUS_ACTIVE}
              JOIN (
                SELECT dmsf_file_id, MAX(updated_at) AS max_updated_at
                  FROM #{rev_table}
                 WHERE deleted = #{DmsfFile::STATUS_ACTIVE}
                 GROUP BY dmsf_file_id
              ) latest_revs
                ON latest_revs.dmsf_file_id = #{file_table}.id
            SQL
            .where(<<~SQL)
              #{target_table}.last_modified_at < #{file_table}.updated_at
              OR #{target_table}.last_modified_at < latest_revs.max_updated_at
            SQL
        end
      end

      def type
        'dmsf-file'
      end

      def url
        {
          controller: 'dmsf_files',
          action: 'show',
          id: @record.source_id
        }
      end
    end
  end
end
