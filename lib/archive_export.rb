# 結果を公開した回を、静的な HTML 一式として storage/archives/<slug>/ に書き出す（管理画面のイベント詳細、または export:archive）。
# 書き出したフォルダは Cloudflare Workers の静的配信で /archives/<slug>/ として公開する。
# Workers は /archives/17/results への要求に results.html をリダイレクトせずに返すため、
# Rails と同じ URL で開けるよう、ページは「URL の末尾 + .html」のファイル名にする。
#
#   index.html                  /archives/<slug>/                     全部門のエントリーと結果（回の入口）
#   results.html                /archives/<slug>/results              index.html と同じ内容
#   entries/<id>/result.html    /archives/<slug>/entries/<id>/result  作品ごとの結果
#   talks/<id>/result.html      /archives/<slug>/talks/<id>/result    LT ごとの結果
#   assets/                     CSS・JS・ロゴ・縮小版の画像
#
# 翌年に画面の見た目を変えても過去の回が崩れないよう、CSS や画像も回のフォルダに入れる。
class ArchiveExport
  class Error < StandardError; end

  ROOT = "storage/archives".freeze
  DETAIL_PREFIX = "../../".freeze
  STATIC_ASSETS = {
    "archive.css" => "app/assets/builds/tailwind.css",
    "archive.js" => "lib/archive_export/archive.js",
    "tokyu-rb-logo.png" => "app/assets/images/tokyu-rb-logo.png"
  }.freeze

  # 描いたページに出てきた縮小版だけを集める。元ファイルには撮影場所（GPS）などが残っているため書き出さない
  class Images
    def initialize
      @variants = {}
    end

    def add(variant)
      image = variant.processed.image
      path = "images/#{image.key}#{image.filename.extension_with_delimiter}"
      @variants[path] ||= image
      path
    end

    def each(&)
      @variants.each(&)
    end

    def size
      @variants.size
    end
  end

  attr_reader :event, :dir

  def self.default_root
    Rails.root.join(ROOT)
  end

  def self.for_slug(slug, **)
    event = Event.find_by(slug: slug.to_s)
    raise Error, "イベントが見つかりません: #{slug}" unless event

    new(event, **)
  end

  # 前回書き出した日時。まだ書き出していなければ nil。
  # ファイルの更新時刻はサーバーの時刻帯（本番のコンテナは UTC）で返るため、画面にそのまま出しても日本時間になるようアプリの時刻帯に直す
  def self.exported_at(event, root: default_root)
    dir = Pathname(root).join(event.slug.to_s)
    dir.mtime.in_time_zone if event.slug.present? && dir.directory?
  end

  # 書き出せるかは「結果を公開しているか」だけで決め、終了（アーカイブへの転送）とは切り離す
  def initialize(event, root: self.class.default_root)
    @event = event
    raise Error, "スラッグが未設定のイベントは書き出せません。編集画面でスラッグを設定してください" if @event.slug.blank?
    raise Error, "結果を公開していないイベントは書き出せません（#{@event.status_label}）" unless @event.results_published?

    @dir = Pathname(root).join(@event.slug)
    @images = Images.new
    @pages = []
  end

  # 途中で失敗したとき、前回の書き出しを消して書きかけのフォルダを残さないよう、
  # 同じ場所の一時フォルダに全部書いてから差し替える。差し替えるのはこの回のフォルダだけにする
  def export!
    @work_dir = dir.dirname.join(".#{dir.basename}.export-#{SecureRandom.hex(4)}")
    write_results
    write_entry_results
    write_talk_results
    write_assets
    replace_dir!
    self
  rescue ActiveStorage::FileNotFoundError, ActionView::Template::Error => e
    # DB だけ戻して storage/ を戻し忘れたときなど。縮小版が作成済みなら画像のコピーで、
    # 未作成なら描画中に元ファイルを読みにいって見つからず、Rails が Template::Error に包んで投げる
    missing = e.is_a?(ActiveStorage::FileNotFoundError) ? e : e.cause
    raise unless missing.is_a?(ActiveStorage::FileNotFoundError)

    raise Error, "画像のファイルが見つかりません（#{missing.message}）。DB と storage/ の両方がそろっているか確かめてください"
  ensure
    FileUtils.rm_rf(@work_dir) if @work_dir
  end

  def page_count
    @pages.size
  end

  def image_count
    @images.size
  end

  private

  def categories
    @categories ||= Category.order(:id).to_a
  end

  # 部門へ進むだけのトップは置かず、回の入口でそのまま全部門を見せる。
  # 終了した回は /events/<slug> も /events/<slug>/results も転送されてくるため、どちらの URL でも開けるよう両方に書く
  def write_results
    results = categories.map { |category| CategoryResult.new(event, category) }
    %w[index.html results.html].each do |path|
      write_page(path, template: "archive_pages/results", assigns: { event: event, results: results })
    end
  end

  # 書き出す範囲は Entries::ResultsController・Talks::ResultsController と揃える
  def write_entry_results
    event.entries.includes(:category, :user).with_attached_images.order(:id).each do |entry|
      result = CategoryResult.new(event, entry.category)
      write_page("entries/#{entry.id}/result.html", template: "entries/results/show", prefix: DETAIL_PREFIX,
                 assigns: { event: event, category: entry.category, entry: entry,
                            placement: result.placement(entry.id), comments: result.comments_for(entry.id) })
    end
  end

  def write_talk_results
    category = Category.find_by_name!(:talk)
    result = CategoryResult.new(event, category)
    event.talks.votable.order(:id).each do |talk|
      write_page("talks/#{talk.id}/result.html", template: "talks/results/show", prefix: DETAIL_PREFIX,
                 assigns: { event: event, category: category, talk: talk,
                            placement: result.placement(talk.id), comments: result.comments_for(talk.id) })
    end
  end

  def write_page(path, template:, assigns:, prefix: "")
    html = without_view_annotations do
      ArchivePagesController.render(template: template,
                                    assigns: assigns.merge(archive_prefix: prefix, archive_images: @images))
    end
    check_relative_links!(path, html)
    write_file(path, html)
    @pages << path
  end

  # ArchivePagesController::Paths が相対パスに差し替えるのは、今のテンプレートが使う URL ヘルパーだけ。
  # 共有の部分テンプレートに別のリンクが増えると、止めたサーバーへの絶対パスが黙って書き出されるため、ここで止める。
  # リクエスト無しで描くのでホスト名は仮の example.org になる。*_url ヘルパーで作った URL もここで見つける
  def check_relative_links!(path, html)
    absolute = html.scan(%r{(?:href|src|action|data-lightbox-src)="((?:/|https?://example\.org)[^"]*)"}).flatten.uniq
    return if absolute.empty?

    raise Error, "#{path} にサイト内の絶対パスがあります（#{absolute.join(', ')}）。ArchivePagesController::Paths で相対パスに差し替えてください"
  end

  # development では HTML にテンプレートのファイル名がコメントで入る。手元で書き出すことが多いので、公開する HTML には残さない
  def without_view_annotations
    original = ActionView::Base.annotate_rendered_view_with_filenames
    ActionView::Base.annotate_rendered_view_with_filenames = false
    yield
  ensure
    ActionView::Base.annotate_rendered_view_with_filenames = original
  end

  def write_assets
    STATIC_ASSETS.each do |name, source|
      file = Rails.root.join(source)
      raise Error, "#{source} がありません（CSS なら bin/rails tailwindcss:build で作る）" unless file.file?

      write_file("assets/#{name}", file.binread)
    end
    @images.each { |path, image| write_file("assets/#{path}", image.download) }
  end

  # DB から何度でも作り直せるため、前回の書き出しは消してよい。
  # 古いフォルダを脇へどけてから入れ替え、入れ替えに失敗したら元に戻す
  def replace_dir!
    old = dir.dirname.join(".#{dir.basename}.old-#{SecureRandom.hex(4)}")
    File.rename(dir, old) if dir.exist?
    begin
      File.rename(@work_dir, dir)
    rescue StandardError
      File.rename(old, dir) if old.exist? && !dir.exist?
      raise
    end
    FileUtils.rm_rf(old)
  end

  def write_file(path, content)
    file = @work_dir.join(path)
    FileUtils.mkdir_p(file.dirname)
    # 実行環境のロケールが UTF-8 でなくても変換で落ちないよう、バイト列のまま書く
    file.binwrite(content)
  end
end
