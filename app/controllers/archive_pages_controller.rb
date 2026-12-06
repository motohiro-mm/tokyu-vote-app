# 結果のアーカイブ（export:archive）を静的な HTML として描画するためだけのコントローラ。ルーティングには載せない。
# 結果画面の部分テンプレートをそのまま使い回し、URL を作るヘルパーだけを書き出し用の相対パスに差し替える。
# ApplicationController を継承しないのは、ログインや staging の Basic 認証など、リクエストを前提にした処理を持ち込まないため
class ArchivePagesController < ActionController::Base
  # include_all_helpers で全コントローラに入ると通常の画面の URL まで書き換わるため、
  # app/helpers ではなくここに置き、このコントローラだけに入れる
  module Paths
    # 公開パスの /archives/<slug>/ から 2 階層上がサイトのトップ
    def archive_site_root_path
      "#{archive_prefix}../../"
    end

    def event_results_path(_slug, category: nil, **)
      "#{archive_prefix}results#{"##{category}" if category}"
    end

    def event_entry_result_path(_slug, entry_id, **)
      "#{archive_prefix}entries/#{entry_id}/result"
    end

    def event_talk_result_path(_slug, talk_id, **)
      "#{archive_prefix}talks/#{talk_id}/result"
    end

    # 画像は元ファイルの URL を出さず、書き出した縮小版への相対パスにする
    def url_for(options = nil)
      archive_image?(options) ? archive_image_path(options) : super
    end

    def polymorphic_url(record, options = {})
      archive_image?(record) ? archive_image_path(record) : super
    end

    def polymorphic_path(record, options = {})
      archive_image?(record) ? archive_image_path(record) : super
    end

    def archive_asset_path(name)
      "#{archive_prefix}assets/#{name}"
    end

    private

    # 回のフォルダ（archives/<slug>/）から見た、今描いているページの位置。全部門の結果（index.html・results.html）は ""、作品・LT の結果は "../../"
    def archive_prefix
      @archive_prefix.to_s
    end

    def archive_image?(record)
      record.is_a?(ActiveStorage::VariantWithRecord)
    end

    def archive_image_path(variant)
      archive_asset_path(@archive_images.add(variant))
    end
  end

  helper Paths
  layout "archive"
end
