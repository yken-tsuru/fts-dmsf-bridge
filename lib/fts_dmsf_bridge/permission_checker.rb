# frozen_string_literal: true

module FtsDmsfBridge
  # DMSF 固有のフォルダ権限（DmsfFolderPermission）とシステムフォルダの閲覧可否を判定する
  class PermissionChecker
    class << self
      # 指定ユーザーから閲覧不可な DMSF フォルダ ID および配下ファイル ID を返す
      def invisible_dmsf_ids(user, project_ids)
        empty = { folder_ids: [], file_ids: [] }
        return empty if user&.admin? || project_ids.blank?

        restricted_folders = fetch_restricted_folders(project_ids)
        return empty if restricted_folders.empty?

        denied_root_ids = restricted_folders.each_with_object([]) do |folder, ids|
          ids << folder.id unless folder_visible?(folder, user)
        end
        return empty if denied_root_ids.empty?

        all_folder_ids = expand_descendant_folder_ids(denied_root_ids)
        file_ids = DmsfFile
                   .where(dmsf_folder_id: all_folder_ids, deleted: DmsfFile::STATUS_ACTIVE)
                   .pluck(:id)

        {
          folder_ids: all_folder_ids,
          file_ids: file_ids
        }
      end

      # 単一フォルダの閲覧可否（親フォルダ権限・システムフォルダ制約を含む）を判定する
      def folder_visible?(folder, user, visited_ids = Set.new)
        return true if user&.admin? || folder.nil?
        return false if visited_ids.include?(folder.id)

        visited_ids.add(folder.id)

        return false unless system_folder_visible?(folder, user)
        return false unless folder_permissions_allowed?(folder, user)

        folder_visible?(folder.dmsf_folder, user, visited_ids)
      end

      private

      # 個別権限またはシステム属性を持つフォルダのみを抽出する
      def fetch_restricted_folders(project_ids)
        permission_folder_ids = DmsfFolderPermission
                                .joins(:dmsf_folder)
                                .where(dmsf_folders: { project_id: project_ids, deleted: DmsfFolder::STATUS_ACTIVE })
                                .distinct
                                .pluck(:dmsf_folder_id)

        scope = DmsfFolder
                .includes(:project, :dmsf_folder_permissions, :dmsf_folder)
                .where(project_id: project_ids, deleted: DmsfFolder::STATUS_ACTIVE)

        if permission_folder_ids.empty?
          scope.where(system: true).to_a
        else
          scope.where(system: true).or(scope.where(id: permission_folder_ids)).to_a
        end
      end

      def system_folder_visible?(folder, user)
        return true unless folder.system
        return false unless user&.allowed_to?(:display_system_folders, folder.project)

        if folder.title != '.Issues' && folder.respond_to?(:issue) && folder.issue
          return folder.issue.visible?(user)
        end

        true
      end

      def folder_permissions_allowed?(folder, user)
        permissions = folder.dmsf_folder_permissions.to_a
        return true if permissions.empty?
        return false unless user&.logged?

        role_ids = user.roles_for_project(folder.project).map(&:id)
        allowed_role_ids = permissions.select { |p| p.object_type == 'Role' }.map(&:object_id)
        return true if role_ids.intersect?(allowed_role_ids)

        allowed_principal_ids = permissions.select { |p| p.object_type == 'User' }.map(&:object_id)
        return true if allowed_principal_ids.include?(user.id)

        user_group_ids = user.groups.pluck(:id)
        allowed_principal_ids.intersect?(user_group_ids)
      end

      # 閲覧不可フォルダの配下にある全サブフォルダ ID を幅優先で収集する
      def expand_descendant_folder_ids(root_ids)
        collected = root_ids.uniq
        frontier = collected

        until frontier.empty?
          children = DmsfFolder
                     .where(dmsf_folder_id: frontier, deleted: DmsfFolder::STATUS_ACTIVE)
                     .pluck(:id) - collected
          break if children.empty?

          collected.concat(children)
          frontier = children
        end

        collected
      end
    end
  end
end
