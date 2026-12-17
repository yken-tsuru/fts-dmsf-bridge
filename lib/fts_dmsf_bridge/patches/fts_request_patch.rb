# frozen_string_literal: true

module FtsDmsfBridge
  module Patches
    # FullTextSearch::Request に dmsf_files / dmsf_folders アクセサを確実に備えるパッチ
    # プラグインの読み込み順によりクラス定義時に未定義だった場合を補完する
    module FtsRequestPatch
      def self.included(base)
        %i[dmsf_files dmsf_folders].each do |attr|
          base.attr_accessor(attr) unless base.method_defined?(attr)
        end
      end
    end
  end
end
