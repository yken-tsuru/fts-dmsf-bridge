# frozen_string_literal: true

module FtsDmsfBridge
  module Patches
    # FullTextSearch::Searcher の PGroonga フィルタに
    # DMSF 固有の個別フォルダ権限・システムフォルダ除外条件を追加するパッチ
    module FtsSearcherPatch
      private

      def filter
        base_filter = super
        return nil if base_filter.nil?

        dmsf_exclusions = build_dmsf_permission_exclusions
        combined = dmsf_exclusions.empty? ? base_filter : ([base_filter] + dmsf_exclusions).join(' ')
        # full_text_search の PGroonga 実装が末尾に `&& pgroonga_tuple_is_alive(ctid)` を連結するため、
        # Groonga の演算子優先順位（&& > &!）で意図せず結合しないようフィルタ全体を括弧で囲む
        "(#{combined})"
      end

      def build_dmsf_permission_exclusions
        user = @request.user
        return [] if user&.admin?

        invisible = PermissionChecker.invisible_dmsf_ids(user, @request.target_project_ids)
        exclusions = []

        if invisible[:folder_ids].present?
          folder_type_id = FullTextSearch::Type.dmsf_folder.id
          exclusions << '&!'
          exclusions << "(source_type_id == #{folder_type_id} && in_values(source_id, #{invisible[:folder_ids].join(', ')}))"
        end

        if invisible[:file_ids].present?
          file_type_id = FullTextSearch::Type.dmsf_file.id
          exclusions << '&!'
          exclusions << "(source_type_id == #{file_type_id} && in_values(source_id, #{invisible[:file_ids].join(', ')}))"
        end

        exclusions
      end
    end
  end
end
