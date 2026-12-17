# frozen_string_literal: true

require 'minitest/autorun'
require 'set'

# Rails 環境なしでも単体で PermissionChecker のコア判定を検証できるテスト
require_relative '../../lib/fts_dmsf_bridge/permission_checker'

class PermissionCheckerTest < Minitest::Test
  FakeRole = Struct.new(:id)
  FakePermission = Struct.new(:object_type, :object_id)

  class FakeGroupRelation
    def initialize(ids)
      @ids = ids
    end

    def pluck(_col)
      @ids
    end
  end

  class FakeUser
    attr_reader :id, :groups

    def initialize(id:, admin: false, logged: true, role_ids: [], group_ids: [], permissions: [])
      @id = id
      @admin = admin
      @logged = logged
      @role_ids = role_ids
      @groups = FakeGroupRelation.new(group_ids)
      @permissions = permissions
    end

    def admin?
      @admin
    end

    def logged?
      @logged
    end

    def roles_for_project(_project)
      @role_ids.map { |rid| FakeRole.new(rid) }
    end

    def allowed_to?(perm, _project)
      @permissions.include?(perm)
    end
  end

  class FakeFolder
    attr_reader :id, :title, :project, :system, :dmsf_folder_permissions, :dmsf_folder, :issue

    def initialize(id:, title: 'folder', project: Object.new, system: false, permissions: [], parent: nil, issue: nil)
      @id = id
      @title = title
      @project = project
      @system = system
      @dmsf_folder_permissions = permissions
      @dmsf_folder = parent
      @issue = issue
    end
  end

  def test_admin_can_view_restricted_and_system_folder
    admin = FakeUser.new(id: 1, admin: true)
    folder = FakeFolder.new(
      id: 10,
      system: true,
      permissions: [FakePermission.new('User', 999)]
    )

    assert FtsDmsfBridge::PermissionChecker.folder_visible?(folder, admin)
  end

  def test_unrestricted_folder_is_visible_to_normal_user
    user = FakeUser.new(id: 2, role_ids: [3])
    folder = FakeFolder.new(id: 11)

    assert FtsDmsfBridge::PermissionChecker.folder_visible?(folder, user)
  end

  def test_role_permission_allows_matching_role_and_denies_others
    allowed_user = FakeUser.new(id: 2, role_ids: [5])
    denied_user = FakeUser.new(id: 3, role_ids: [6])
    folder = FakeFolder.new(id: 12, permissions: [FakePermission.new('Role', 5)])

    assert FtsDmsfBridge::PermissionChecker.folder_visible?(folder, allowed_user)
    refute FtsDmsfBridge::PermissionChecker.folder_visible?(folder, denied_user)
  end

  def test_user_and_group_permissions_work_correctly
    allowed_direct = FakeUser.new(id: 10)
    allowed_group = FakeUser.new(id: 11, group_ids: [50])
    denied_user = FakeUser.new(id: 12, group_ids: [60])
    folder = FakeFolder.new(
      id: 13,
      permissions: [
        FakePermission.new('User', 10),
        FakePermission.new('User', 50)
      ]
    )

    assert FtsDmsfBridge::PermissionChecker.folder_visible?(folder, allowed_direct)
    assert FtsDmsfBridge::PermissionChecker.folder_visible?(folder, allowed_group)
    refute FtsDmsfBridge::PermissionChecker.folder_visible?(folder, denied_user)
  end

  def test_child_folder_inherits_parent_folder_restriction
    denied_user = FakeUser.new(id: 2, role_ids: [6])
    parent = FakeFolder.new(id: 20, permissions: [FakePermission.new('Role', 5)])
    child = FakeFolder.new(id: 21, parent: parent)

    refute FtsDmsfBridge::PermissionChecker.folder_visible?(child, denied_user)
  end

  def test_system_folder_requires_display_system_folders_permission
    without_perm = FakeUser.new(id: 2, permissions: [])
    with_perm = FakeUser.new(id: 3, permissions: [:display_system_folders])
    system_folder = FakeFolder.new(id: 30, title: '.Issues', system: true)

    refute FtsDmsfBridge::PermissionChecker.folder_visible?(system_folder, without_perm)
    assert FtsDmsfBridge::PermissionChecker.folder_visible?(system_folder, with_perm)
  end

  def test_anonymous_user_cannot_view_permission_restricted_folder
    anon = FakeUser.new(id: 0, logged: false)
    folder = FakeFolder.new(id: 40, permissions: [FakePermission.new('Role', 1)])

    refute FtsDmsfBridge::PermissionChecker.folder_visible?(folder, anon)
  end
end
