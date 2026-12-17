# frozen_string_literal: true

# test-env（Redmine 6.1 + PGroonga + ChupaText + redmine_dmsf + full_text_search）上での
# fts_dmsf_bridge エンドツーエンド結合検証スクリプト
#
# 実行例:
#   docker compose -f test-env/docker-compose.fts-dmsf.yml exec -T -u redmine -e RAILS_ENV=production \
#     redmine bundle exec rails runner /usr/src/redmine/plugins/fts_dmsf_bridge/test/integration/verify_fts_dmsf_bridge.rb

require 'fileutils'
require 'zip'

$stdout.sync = true
$stderr.sync = true

def assert_true(cond, message)
  if cond
    puts "[PASS] #{message}"
  else
    warn "[FAIL] #{message}"
    exit 1
  end
end

# 最小限の有効な PDF バイナリを生成（ASCII 文字列を本文として格納）
def build_minimal_pdf(text)
  stream = "BT /F1 12 Tf 72 720 Td (#{text}) Tj ET\n"
  objects = []
  objects << "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
  objects << "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n"
  objects << "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>\nendobj\n"
  objects << "4 0 obj\n<< /Length #{stream.bytesize} >>\nstream\n#{stream}endstream\nendobj\n"
  objects << "5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n"

  pdf = +"%PDF-1.4\n"
  offsets = [0]
  objects.each do |obj|
    offsets << pdf.bytesize
    pdf << obj
  end
  xref_pos = pdf.bytesize
  pdf << "xref\n0 #{objects.size + 1}\n"
  pdf << "0000000000 65535 f \n"
  offsets[1..].each { |off| pdf << format("%010d 00000 n \n", off) }
  pdf << "trailer\n<< /Size #{objects.size + 1} /Root 1 0 R >>\nstartxref\n#{xref_pos}\n%%EOF\n"
  pdf
end

# 最小限の有効な DOCX（Office Open XML）バイナリを生成（日本語本文を格納）
def build_minimal_docx(text)
  buffer = Zip::OutputStream.write_buffer do |zos|
    zos.put_next_entry('[Content_Types].xml')
    zos.write(<<~XML)
      <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
      <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
      </Types>
    XML

    zos.put_next_entry('_rels/.rels')
    zos.write(<<~XML)
      <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
      <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
      </Relationships>
    XML

    zos.put_next_entry('word/document.xml')
    zos.write(<<~XML)
      <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
      <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:body>
          <w:p><w:r><w:t>#{text}</w:t></w:r></w:p>
        </w:body>
      </w:document>
    XML
  end
  buffer.string
end

def create_dmsf_file_with_revision(project:, folder:, user:, name:, title:, description:, comment:, content:, mime_type:)
  file = DmsfFile.new(project: project, dmsf_folder: folder, name: name)
  file.save!

  rev = DmsfFileRevision.new(
    dmsf_file: file,
    user: user,
    name: name,
    title: title,
    description: description,
    comment: comment,
    major_version: 1,
    minor_version: 0,
    mime_type: mime_type,
    size: content.bytesize
  )
  rev.disk_filename = rev.new_storage_filename
  disk_path = rev.disk_file(search_if_not_exists: false)
  FileUtils.mkdir_p(File.dirname(disk_path))
  File.binwrite(disk_path, content)
  rev.save!
  [file, rev]
end

def add_dmsf_revision(file:, prev_rev:, user:, title:, description:, comment:, content:, mime_type:)
  rev = DmsfFileRevision.new(
    dmsf_file: file,
    source_revision: prev_rev,
    user: user,
    name: file.name,
    title: title,
    description: description,
    comment: comment,
    major_version: prev_rev.major_version + 1,
    minor_version: 0,
    mime_type: mime_type,
    size: content.bytesize
  )
  rev.disk_filename = rev.new_storage_filename
  disk_path = rev.disk_file(search_if_not_exists: false)
  FileUtils.mkdir_p(File.dirname(disk_path))
  File.binwrite(disk_path, content)
  rev.save!
  rev
end

def flush_async_jobs
  adapter = ActiveJob::Base.queue_adapter
  if adapter.is_a?(ActiveJob::QueueAdapters::AsyncAdapter)
    # 実行中ジョブ完了まで短時間待機
    sleep 1.5
  end
end

def fts_search(user:, query:, project: nil, types: nil)
  params = { 'q' => query }
  if types
    Redmine::Search.available_search_types.each { |t| params[t] = '0' }
    types.each { |t| params[t] = '1' }
  end
  req = FullTextSearch::Request.new(params)
  req.user = user
  req.project = project
  req.scope = project ? nil : 'all'
  req.offset = 0
  req.limit = 50
  FullTextSearch::Searcher.new(req).search
end

puts '=== fts_dmsf_bridge 結合検証を開始します ==='

admin = User.find_by!(login: 'systemadmin')
normal_user = User.find_by!(login: 'user001')
User.current = admin

# 既存テストプロジェクトがあれば掃除
%w[fts-dmsf-pub fts-dmsf-priv].each do |ident|
  Project.find_by(identifier: ident)&.destroy
end

# DMSF 閲覧権限付きロールを確保
member_role = Role.find_by(name: '開発者') || Role.where(builtin: 0).first!
%i[view_dmsf_files view_dmsf_folders].each do |perm|
  member_role.add_permission!(perm) unless member_role.has_permission?(perm)
end

pub_project = Project.create!(
  name: 'FTS DMSF 公開検証プロジェクト',
  identifier: 'fts-dmsf-pub',
  is_public: true,
  enabled_module_names: %w[issue_tracking wiki dmsf]
)
Member.create!(project: pub_project, principal: normal_user, roles: [member_role])

priv_project = Project.create!(
  name: 'FTS DMSF 非公開検証プロジェクト',
  identifier: 'fts-dmsf-priv',
  is_public: false,
  enabled_module_names: %w[issue_tracking dmsf]
)

begin
  # 1. 公開フォルダ & 個別権限フォルダ作成
  pub_folder = DmsfFolder.create!(
    project: pub_project,
    user: admin,
    title: '開発仕様書フォルダ',
    description: '設計ドキュメント格納用の公開フォルダです'
  )

  restricted_folder = DmsfFolder.create!(
    project: pub_project,
    user: admin,
    title: '管理者限定フォルダ',
    description: '役員および管理者のみ参照可能な機密エリアです'
  )
  DmsfFolderPermission.create!(
    dmsf_folder: restricted_folder,
    object_type: 'User',
    object_id: admin.id
  )

  # 2. 各種ファイル登録（テキスト / PDF / DOCX / 制限フォルダ内 / 非公開PJ内）
  txt_file, txt_rev1 = create_dmsf_file_with_revision(
    project: pub_project,
    folder: pub_folder,
    user: admin,
    name: 'hybrid_guide.txt',
    title: 'ハイブリッド検索ガイド',
    description: '日本語ドキュメントの検索検証用テキスト',
    comment: '初版登録コメント',
    content: "PGroonga全文検索ハイブリッド検証ガイドの本文です。\n独自キーワード: アルファ検証トークン。",
    mime_type: 'text/plain'
  )

  pdf_file, = create_dmsf_file_with_revision(
    project: pub_project,
    folder: pub_folder,
    user: admin,
    name: 'architecture.pdf',
    title: 'アーキテクチャ図',
    description: 'PDFテキスト抽出テスト',
    comment: 'PDF初版',
    content: build_minimal_pdf('ChupaTextPdfExtractionToken9981'),
    mime_type: 'application/pdf'
  )

  docx_file, = create_dmsf_file_with_revision(
    project: pub_project,
    folder: pub_folder,
    user: admin,
    name: 'design_spec.docx',
    title: '詳細設計書',
    description: 'Office文書テキスト抽出テスト',
    comment: 'DOCX初版',
    content: build_minimal_docx('ワード文書内オリジナル設計フレーズ7742'),
    mime_type: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
  )

  restricted_file, = create_dmsf_file_with_revision(
    project: pub_project,
    folder: restricted_folder,
    user: admin,
    name: 'secret_memo.txt',
    title: '機密メモ',
    description: '個別フォルダ権限テスト',
    comment: '機密初版',
    content: '管理者限定シークレットフレーズ5511',
    mime_type: 'text/plain'
  )

  priv_file, = create_dmsf_file_with_revision(
    project: priv_project,
    folder: nil,
    user: admin,
    name: 'private_plan.txt',
    title: '非公開計画書',
    description: '非公開プロジェクト権限テスト',
    comment: '非公開初版',
    content: '非公開プロジェクト専用フレーズ3322',
    mime_type: 'text/plain'
  )

  # テスト環境での非同期ジョブ完了待ち
  flush_async_jobs

  # 検証A: テキスト本文・フォルダ説明の日本語全文検索
  r_txt = fts_search(user: normal_user, query: 'アルファ検証トークン')
  assert_true(r_txt.records.any? { |t| t.source_id == txt_file.id && t._type == 'dmsf-file' },
              'テキストファイル本文（日本語）が通常検索でヒットする')

  r_folder = fts_search(user: normal_user, query: '設計ドキュメント格納用')
  assert_true(r_folder.records.any? { |t| t.source_id == pub_folder.id && t._type == 'dmsf-folder' },
              'DMSF フォルダの説明文が通常検索でヒットする')

  # 検証B: ChupaText 経由での PDF・DOCX 本文抽出検索
  r_pdf = fts_search(user: normal_user, query: 'ChupaTextPdfExtractionToken9981')
  assert_true(r_pdf.records.any? { |t| t.source_id == pdf_file.id },
              'PDF ファイル本文が ChupaText 経由で抽出されヒットする')

  r_docx = fts_search(user: normal_user, query: 'ワード文書内オリジナル設計フレーズ7742')
  assert_true(r_docx.records.any? { |t| t.source_id == docx_file.id },
              'DOCX（Office）ファイル本文（日本語）が ChupaText 経由で抽出されヒットする')

  # 検証C: 権限制御（非公開プロジェクト + 個別フォルダ権限）
  r_priv_admin = fts_search(user: admin, query: '非公開プロジェクト専用フレーズ3322')
  r_priv_user = fts_search(user: normal_user, query: '非公開プロジェクト専用フレーズ3322')
  assert_true(r_priv_admin.records.any? { |t| t.source_id == priv_file.id },
              '非公開プロジェクトの DMSF ファイルは管理者でヒットする')
  assert_true(r_priv_user.n_hits == 0,
              '非公開プロジェクトの DMSF ファイルは権限のない一般ユーザーで0件')

  r_rest_file_admin = fts_search(user: admin, query: '管理者限定シークレットフレーズ5511')
  r_rest_file_user = fts_search(user: normal_user, query: '管理者限定シークレットフレーズ5511')
  assert_true(r_rest_file_admin.records.any? { |t| t.source_id == restricted_file.id },
              '個別権限フォルダ内のファイルは許可ユーザー（管理者）でヒットする')
  assert_true(r_rest_file_user.n_hits == 0,
              '個別権限フォルダ内のファイルは未許可ユーザー（user001）で0件')

  r_rest_dir_admin = fts_search(user: admin, query: '役員および管理者のみ参照可能')
  r_rest_dir_user = fts_search(user: normal_user, query: '役員および管理者のみ参照可能')
  assert_true(r_rest_dir_admin.records.any? { |t| t.source_id == restricted_folder.id },
              '個別権限フォルダ自体は管理者でヒットする')
  assert_true(r_rest_dir_user.n_hits == 0,
              '個別権限フォルダ自体は未許可ユーザー（user001）で0件')

  # 検証D: リビジョン追加（最新リビジョンのみ検索対象、旧リビジョンは非ヒット）
  add_dmsf_revision(
    file: txt_file,
    prev_rev: txt_rev1,
    user: admin,
    title: 'ハイブリッド検索ガイド v2',
    description: '改訂版の説明文',
    comment: '第2版更新',
    content: '改訂版リビジョン専用ベータキーワード8899',
    mime_type: 'text/plain'
  )
  flush_async_jobs

  r_old_rev = fts_search(user: normal_user, query: 'アルファ検証トークン')
  r_new_rev = fts_search(user: normal_user, query: 'ベータキーワード8899')
  assert_true(r_old_rev.n_hits == 0,
              "旧リビジョン本文のキーワードはリビジョン更新後にヒットしない (actual=#{r_old_rev.n_hits}, recs=#{r_old_rev.records.map { |t| [t.id, t._type, t.source_id, t.title] }.inspect})")
  assert_true(r_new_rev.records.any? { |t| t.source_id == txt_file.id },
              '最新リビジョン本文のキーワードが自動同期されてヒットする')

  # 検証E: 論理削除（ゴミ箱移動）と復元
  assert_true(txt_file.reload.delete(commit: false), 'DMSF ファイルの論理削除（ゴミ箱移動）が成功する')
  flush_async_jobs
  r_deleted = fts_search(user: normal_user, query: 'ベータキーワード8899')
  assert_true(r_deleted.n_hits == 0,
              '論理削除（ゴミ箱移動）したファイルは検索結果から除外される')

  assert_true(txt_file.reload.restore, 'DMSF ファイルの復元が成功する')
  flush_async_jobs
  r_restored = fts_search(user: normal_user, query: 'ベータキーワード8899')
  assert_true(r_restored.records.any? { |t| t.source_id == txt_file.id },
              '復元したファイルは再び検索ヒットする')

  # 検証F: full_text_search:synchronize（BatchRunner）による一括再インデックス
  FullTextSearch::Target.dmsf_files.delete_all
  FullTextSearch::Target.dmsf_folders.delete_all
  FtsDmsfBridge.flush_pgroonga_cache!
  r_after_del = fts_search(user: normal_user, query: 'ベータキーワード8899')
  assert_true(r_after_del.n_hits == 0,
              "ターゲット削除直後は0件になる (actual=#{r_after_del.n_hits})")

  FullTextSearch::BatchRunner.new(show_progress: false).synchronize(extract_text: :immediate)
  r_sync_file = fts_search(user: normal_user, query: 'ベータキーワード8899')
  r_sync_folder = fts_search(user: normal_user, query: '設計ドキュメント格納用')
  assert_true(r_sync_file.records.any? { |t| t.source_id == txt_file.id },
              'BatchRunner#synchronize で DMSF ファイルが一括再インデックスされる')
  assert_true(r_sync_folder.records.any? { |t| t.source_id == pub_folder.id },
              'BatchRunner#synchronize で DMSF フォルダが一括再インデックスされる')

  # 検証G: 検索種別フィルタ（dmsf_files のみ / dmsf_folders のみ）
  r_only_folders = fts_search(user: normal_user, query: 'ベータキーワード8899', types: ['dmsf_folders'])
  assert_true(r_only_folders.n_hits == 0,
              '検索種別を dmsf_folders のみに絞ると DMSF ファイルは除外される')
  r_only_files = fts_search(user: normal_user, query: 'ベータキーワード8899', types: ['dmsf_files'])
  assert_true(r_only_files.records.any? { |t| t.source_id == txt_file.id },
              '検索種別を dmsf_files のみに絞ると DMSF ファイルがヒットする')

  puts '=== すべての結合検証に合格しました！ ==='
ensure
  # テスト用プロジェクトをクリーンアップ（KEEP_TEST_DATA=1 の場合は残す）
  unless ENV['KEEP_TEST_DATA'] == '1'
    pub_project&.reload&.destroy
    priv_project&.reload&.destroy
    puts '[CLEANUP] 結合検証用の仮プロジェクトを削除しました。'
  end
end
