# frozen_string_literal: true

require 'minitest/autorun'

# FullTextSearch の基底クラスを軽量スタブ化して純粋ロジックを単体検証する
unless defined?(FullTextSearch::Mapper)
  module FullTextSearch
    class Mapper; end
    class RedmineMapper; end
    class FtsMapper; end
  end
end

require_relative '../../lib/fts_dmsf_bridge/dmsf_file_mapper'

class DmsfMapperLogicTest < Minitest::Test
  def mapper_class
    FtsDmsfBridge::DmsfFileMapper::RedmineMapper
  end

  def test_build_title_omits_duplicate_title_matching_filename_or_stem
    assert_equal 'spec_v1.pdf', mapper_class.build_title('spec_v1.pdf', 'spec_v1.pdf')
    assert_equal 'spec_v1.pdf', mapper_class.build_title('spec_v1.pdf', 'spec_v1')
    assert_equal 'spec_v1.pdf', mapper_class.build_title('spec_v1.pdf', 'spec v1')
    assert_equal 'spec_v1.pdf', mapper_class.build_title('spec_v1.pdf', '')
  end

  def test_build_title_appends_distinct_revision_title
    assert_equal 'spec_v1.pdf (設計書 第1版)', mapper_class.build_title('spec_v1.pdf', '設計書 第1版')
  end

  def test_build_metadata_contents_deduplicates_and_strips_blanks
    result = mapper_class.build_metadata_contents('設計書', '  PGroonga検索仕様  ', '設計書')
    assert_equal %w[設計書 PGroonga検索仕様], result

    empty_result = mapper_class.build_metadata_contents(nil, '   ', '')
    assert_equal [], empty_result
  end

  def test_resolve_content_type_fallbacks_for_common_office_and_text_formats
    assert_equal 'application/pdf', mapper_class.resolve_content_type('manual.pdf', nil)
    assert_equal(
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      mapper_class.resolve_content_type('report.docx', 'application/octet-stream')
    )
    assert_equal(
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      mapper_class.resolve_content_type('sheet.xlsx', '')
    )
    assert_equal 'text/plain', mapper_class.resolve_content_type('notes.txt', 'application/octet-stream')
  end

  def test_resolve_content_type_handles_tar_archives_and_preserves_explicit_mime
    assert_equal 'application/gzip', mapper_class.resolve_content_type('archive.tar.gz', 'application/x-tar')
    assert_equal 'application/x-bzip2', mapper_class.resolve_content_type('archive.tar.bz2', 'application/x-tar')
    assert_equal 'text/markdown', mapper_class.resolve_content_type('README.md', 'text/markdown')
  end
end
