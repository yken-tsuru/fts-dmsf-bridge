# frozen_string_literal: true

module FtsDmsfBridge
  module Patches
    # FullTextSearch::Type に DMSF 用の検索対象種別を追加するパッチ
    module FtsTypePatch
      def dmsf_file
        find_or_create_by(name: 'DmsfFile')
      end

      def dmsf_folder
        find_or_create_by(name: 'DmsfFolder')
      end
    end
  end
end
