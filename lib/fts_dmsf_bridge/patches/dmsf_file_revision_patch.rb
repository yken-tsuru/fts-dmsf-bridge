# frozen_string_literal: true

module FtsDmsfBridge
  module Patches
    # DmsfFileRevision の作成・更新・削除時に親 DmsfFile の FTS インデックスを再同期するパッチ
    module DmsfFileRevisionPatch
      def self.included(base)
        base.after_commit :sync_parent_dmsf_file_to_fts, on: %i[create update destroy]
      end

      private

      def sync_parent_dmsf_file_to_fts
        return if dmsf_file_id.blank?

        parent_file = DmsfFile.find_by(id: dmsf_file_id)
        return unless parent_file

        DmsfFileMapper.after_commit(parent_file)
      end
    end
  end
end
