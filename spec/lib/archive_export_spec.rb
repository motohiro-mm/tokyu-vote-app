require "rails_helper"

RSpec.describe ArchiveExport do
  let(:root) { Pathname(Dir.mktmpdir) }
  let(:food) { create(:category, category_name: :food) }
  let(:drink) { create(:category, category_name: :drink) }
  let(:talk_category) { create(:category, category_name: :talk) }
  let(:event) { create(:event, status: :closed, slug: "17", title: "TokyuRuby会議17") }

  before do
    food
    drink
    talk_category
  end

  after { FileUtils.rm_rf(root) }

  def export
    described_class.new(event, root: root).export!
  end

  def html_files
    Dir.glob(root.join("17/**/*.html"))
  end

  def attach_image(entry)
    # 縮小版を実際に作らせるため、Vips で読める本物の画像を付ける
    jpeg = Vips::Image.black(40, 30).write_to_buffer(".jpg")
    entry.images.attach(io: StringIO.new(jpeg), filename: "photo.jpg", content_type: "image/jpeg")
  end

  it "回の入口・全部門の結果・作品と LT ごとの結果・アセットを、Workers で URL と同じ名前になるよう書き出す" do
    entry = create(:entry, event: event, category: food, title: "唐揚げ")
    talk = create(:talk, event: event, title: "Rubyの話")
    create(:talk, event: event, title: "欠席した話", status: :canceled)

    export

    expect(root.join("17")).to exist
    %W[index.html results.html entries/#{entry.id}/result.html talks/#{talk.id}/result.html
       assets/archive.css assets/archive.js assets/tokyu-rb-logo.png].each do |path|
      expect(root.join("17", path)).to be_file, path
    end
    # 結果画面に出さないキャンセル済みの LT は書き出さない
    expect(Dir.glob(root.join("17/talks/*")).size).to eq 1
  end

  it "全部門の結果を 1 ページに並べ、部門名の id で飛べるようにする" do
    entry = create(:entry, event: event, category: food, title: "唐揚げ")
    create(:vote, entry: entry, comment: "おいしかった")

    export

    html = root.join("17/results.html").read
    expect(html).to include(%(id="food"), %(id="drink"), %(id="talk"), "飯王（単品王）", "唐揚げ", "おいしかった")
    # 大見出しは回の名前だけにし、部門はその下の見出しにする
    expect(html.scan("<h1").size).to eq 1
    expect(html).to match(%r{<h1[^>]*>TokyuRuby会議17</h1>})
    # 全エントリーも並べるページなので、見出しでもそう呼ぶ
    expect(html).to include("飯王のエントリー・結果")
  end

  it "票もコメントも付かなかったエントリーと LT も、結果のページに並べて個別の結果へ飛べるようにする" do
    entry = create(:entry, event: event, category: food, title: "票の無い唐揚げ", description: "二度揚げです")
    talk = create(:talk, event: event, title: "票の無い話", description: "5分で話します")

    export

    doc = Nokogiri::HTML(root.join("17/results.html").read)
    expect(doc.at_css(%(#food a[href="entries/#{entry.id}/result"]))&.text).to eq "票の無い唐揚げ"
    expect(doc.at_css(%(#talk a[href="talks/#{talk.id}/result"]))&.text).to eq "票の無い話"
    # 個別のページを開かなくても何を出したか分かるよう、説明も一覧に出す
    expect(doc.at_css("#food").text).to include("二度揚げです")
    expect(doc.at_css("#talk").text).to include("5分で話します")
    # エントリーの無い部門は、空であることが分かるようにする
    expect(doc.at_css("#drink").text).to include("エントリーはありませんでした。")
  end

  it "リンクは相対パスにし、Rails の URL・投票フォーム・importmap を残さない" do
    entry = create(:entry, event: event, category: food, title: "唐揚げ")
    talk = create(:talk, event: event)
    create(:vote, entry: entry, comment: "おいしかった")
    create(:talk_vote, talk: talk, comment: "よかった")

    export

    html_files.each do |file|
      html = File.read(file)
      expect(html).to include('<meta charset="utf-8">'), file
      expect(html).not_to match(%r{/events/|/rails/|<form|csrf-token|importmap}), file

      path = Pathname(file).relative_path_from(root)
      logo_link = Nokogiri::HTML(html).at_css("header a")["href"]
      expect(URI.join("https://example.org/archives/#{path}", logo_link).path).to eq("/")
    end

    # 部門へ進むだけのトップは置かず、回の入口でも結果のページと同じものを見せる
    expect(root.join("17/index.html").read).to eq root.join("17/results.html").read
    # どちらの URL で開いても同じページの中で部門へ飛べるよう、ページ名を付けないリンクにする
    expect(root.join("17/index.html").read).to include(%(href="#food"))
    expect(root.join("17/results.html").read).to include(%(href="entries/#{entry.id}/result"), %(href="talks/#{talk.id}/result"))
    detail = root.join("17/entries/#{entry.id}/result.html").read
    expect(detail).to include(%(href="../../results#food"), %(href="../../assets/archive.css"))
  end

  it "画像はページに出てくる縮小版だけを書き出し、元ファイルは入れない" do
    entry = create(:entry, event: event, category: food, title: "唐揚げ")
    attach_image(entry)
    create(:vote, entry: entry, comment: "おいしかった")
    original = entry.images.first.blob

    archive = export

    images = Dir.glob(root.join("17/assets/images/*")).map { |file| File.basename(file) }
    expect(images).not_to be_empty
    expect(archive.image_count).to eq images.size
    expect(images).not_to include(a_string_starting_with(original.key))

    # HTML から指している画像がすべて書き出されている
    html_files.each do |file|
      File.read(file).scan(/(?:src|data-lightbox-src)="([^"]*images[^"]*)"/).flatten.each do |src|
        expect(Pathname(file).dirname.join(src)).to be_file, "#{file}: #{src}"
      end
    end
  end

  it "すべてのページに、問い合わせ先として主催のメールアドレスを出す" do
    create(:entry, event: event, category: food)
    create(:talk, event: event)

    export

    # 回の入口・全部門の結果・作品の結果・LT の結果
    expect(html_files.size).to eq 4
    html_files.each do |file|
      footer = Nokogiri::HTML(File.read(file)).at_css("footer")
      expect(footer&.text).to include("tokyurubykaigi_at_googlegroups.com"), file
    end
  end

  it "コメントは本文だけを出し、誰が書いたかは出さない" do
    entry = create(:entry, event: event, category: food)
    voter = create(:user, name: "とうひょうしゃ")
    create(:vote, entry: entry, user: voter, comment: "おいしかった")

    export

    html_files.each { |file| expect(File.read(file)).not_to include("とうひょうしゃ"), file }
  end

  it "書き出し直すとその回のフォルダだけを作り直し、ほかの回は残す" do
    other = root.join("16/index.html")
    FileUtils.mkdir_p(other.dirname)
    other.write("16")
    stale = root.join("17/entries/999/result.html")
    FileUtils.mkdir_p(stale.dirname)
    stale.write("old")

    export

    expect(stale).not_to exist
    expect(other.read).to eq "16"
  end

  it "途中で失敗したら前回の書き出しを残し、書きかけのフォルダを残さない" do
    entry = create(:entry, event: event, category: food, title: "唐揚げ")
    attach_image(entry)
    export
    before = Dir.glob(root.join("17/**/*")).sort

    # DB だけ戻して storage/ を戻し忘れた状態（縮小版の記録はあるがファイルが無い）
    Dir.glob(root.join("17/assets/images/*")).each do |file|
      blob = ActiveStorage::Blob.find_by!(key: File.basename(file, ".*"))
      FileUtils.rm_f(blob.service.path_for(blob.key))
    end

    expect { export }.to raise_error(ArchiveExport::Error, /画像のファイルが見つかりません/)
    expect(Dir.glob(root.join("17/**/*")).sort).to eq before
    expect(Dir.children(root)).to eq [ "17" ]
  end

  it "縮小版がまだ無く元ファイルも欠けているときも、画像が無いと分かるエラーにする" do
    entry = create(:entry, event: event, category: food)
    attach_image(entry)
    original = entry.images.first.blob
    FileUtils.rm_f(original.service.path_for(original.key))

    expect { export }.to raise_error(ArchiveExport::Error, /画像のファイルが見つかりません/)
    expect(root).to be_empty
  end

  it "画像が欠けている以外の描画エラーは、そのまま伝える" do
    create(:entry, event: event, category: food)
    # Template::Error は描画中に起きた例外（$!）を包んで作られるため、rescue の中で投げる
    allow(ArchivePagesController).to receive(:render) do
      raise ArgumentError, "壊れたテンプレート"
    rescue ArgumentError
      raise ActionView::Template::Error, "archive_pages/results"
    end

    expect { export }.to raise_error(ActionView::Template::Error) { |error| expect(error.cause).to be_a(ArgumentError) }
    expect(root).to be_empty
  end

  it "サイト内の絶対パスやドメイン付きの URL が残るページは書き出さずに止める" do
    create(:entry, event: event, category: food)
    allow(ArchivePagesController).to receive(:render).and_return(%(<a href="http://example.org/events/17">作品</a>))

    expect { export }.to raise_error(ArchiveExport::Error, %r{http://example.org/events/17})
  end

  it "サイト内の絶対パスが残るページは書き出さずに止める" do
    create(:entry, event: event, category: food)
    export
    allow(ArchivePagesController).to receive(:render).and_return(%(<meta charset="utf-8"><a href="/events/17/entries/1">作品</a>))

    expect { export }.to raise_error(ArchiveExport::Error, %r{index.html にサイト内の絶対パスがあります（/events/17/entries/1）})
    expect(root.join("17/index.html").read).not_to include("/events/17/entries/1")
    expect(Dir.children(root)).to eq [ "17" ]
  end

  it "結果を公開していない回は書き出さない" do
    %i[preparing open counting].each do |status|
      event.update!(status: status)

      expect { export }.to raise_error(ArchiveExport::Error, /結果を公開していない/)
    end
    expect(root.join("17")).not_to exist
  end

  it "終了した回も書き出せる" do
    event.update!(status: :finished)

    expect { export }.not_to raise_error
  end

  it "スラッグが未設定の回は書き出さない" do
    event.update_columns(slug: nil)

    expect { export }.to raise_error(ArchiveExport::Error, /スラッグが未設定/)
  end

  it "前回書き出した日時を返し、まだ書き出していなければ nil を返す" do
    expect(described_class.exported_at(event, root: root)).to be_nil

    export

    exported_at = described_class.exported_at(event, root: root)
    expect(exported_at).to be_within(1.minute).of(Time.current)
    # サーバーの時刻帯が UTC でも、管理画面には日本時間で出す
    expect(exported_at.time_zone.name).to eq "Asia/Tokyo"
  end

  it "存在しない slug ではエラーにする" do
    expect { described_class.for_slug("missing", root: root) }.to raise_error(ArchiveExport::Error, /見つかりません/)
  end
end
