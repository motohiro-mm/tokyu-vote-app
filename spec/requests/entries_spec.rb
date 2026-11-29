require "rails_helper"

RSpec.describe "エントリー", type: :request do
  let(:event) { create(:event, status: :open) }
  let!(:food) { create(:category, category_name: :food) }
  let(:user) { create(:user) }

  before { sign_in(user) }

  it "登録できる" do
    expect {
      post event_entries_path(event.slug, category: "food"), params: { entry: { title: "唐揚げ" } }
    }.to change(Entry, :count).by(1)
  end

  it "画像5枚を登録でき、投票一覧と結果には先頭の画像を、詳細には全画像を表示する" do
    png = Rails.root.join("public/icon.png")
    names = %w[entry.heic second.png third.png fourth.png fifth.png]
    photos = [ fixture_file_upload(names.first, "application/octet-stream") ]
    photos.concat(names.drop(1).map { |name| Rack::Test::UploadedFile.new(png, "image/png", true, original_filename: name) })
    post event_entries_path(event.slug, category: "food"), params: { entry: { title: "唐揚げ", images: photos } }
    expect(response).to redirect_to(event_entries_completions_path(event.slug, category: "food"))
    entry = event.entries.find_by!(title: "唐揚げ")

    get event_entries_path(event.slug, category: "food")
    expect(response.body).to include("/entry.heic")
    expect(Nokogiri::HTML(response.body).css("main li img").size).to eq(1)

    get event_entry_path(event.slug, entry, category: "food")
    images = Nokogiri::HTML(response.body).css('img[alt="唐揚げ"]')
    expect(images.map { |image| File.basename(image["src"]) }).to eq(names)
    # 元ファイルには撮影場所などが残っているため、PNG も含めてすべて縮小版の URL で配る
    expect(images.map { |image| image["src"] }).to all(include("/representations/"))
    # 縮小版の URL に含まれる ID から元ファイルの URL を組み立てても取得できない
    signed_id = images.first["src"][%r{/representations/redirect/([^/]+)/}, 1]
    [ "redirect/", "proxy/", "" ].each do |kind|
      get "/rails/active_storage/blobs/#{kind}#{signed_id}/entry.heic"
      expect(response).to have_http_status(:not_found)
    end

    get images.first["src"]
    follow_redirect!
    expect(response.media_type).to eq("image/jpeg")
    expect(response.body.b).to start_with("\xFF\xD8\xFF".b)

    get images[1]["src"]
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("image/png")

    create(:vote, entry: entry, comment: "おいしかった")
    event.closed!
    get event_results_path(event.slug, category: "food")
    expect(response.body).to include("/entry.heic")
    expect(response.body).not_to include(*names.drop(1).map { |name| "/#{name}" })
  end

  it "サムネに選んだ画像を先頭にして登録し、投票一覧に表示する" do
    png = Rails.root.join("public/icon.png")
    names = %w[first.png second.png third.png]
    photos = names.map { |name| Rack::Test::UploadedFile.new(png, "image/png", true, original_filename: name) }

    post event_entries_path(event.slug, category: "food"),
         params: { entry: { title: "唐揚げ", images: photos }, thumbnail_index: "2" }

    entry = event.entries.find_by!(title: "唐揚げ")
    get event_entry_path(event.slug, entry, category: "food")
    images = Nokogiri::HTML(response.body).css('img[alt="唐揚げ"]')
    expect(images.map { |image| File.basename(image["src"]) }).to eq(%w[third.png first.png second.png])

    get event_entries_path(event.slug, category: "food")
    expect(Nokogiri::HTML(response.body).at_css("main li img")["src"]).to end_with("/third.png")
  end

  it "登録画面のサムネ選択に、選ぶ目的とほかの画像の表示先を説明する" do
    get new_event_entry_path(event.slug, category: "food")
    fieldset = Nokogiri::HTML(response.body).at_css('fieldset[data-thumbnail-picker-target="fieldset"]')
    hint = fieldset.at_css("##{fieldset['aria-describedby']}")
    expect(hint.text.strip).to eq("投票ページの一覧に表示する1枚を選んでください。ほかの画像は詳細画面で表示します。")
  end

  it "サムネの指定が画像の範囲外なら選んだ順のまま登録する" do
    png = Rails.root.join("public/icon.png")
    names = %w[first.png second.png]
    photos = names.map { |name| Rack::Test::UploadedFile.new(png, "image/png", true, original_filename: name) }

    post event_entries_path(event.slug, category: "food"),
         params: { entry: { title: "唐揚げ", images: photos }, thumbnail_index: "5" }

    entry = event.entries.find_by!(title: "唐揚げ")
    get event_entry_path(event.slug, entry, category: "food")
    images = Nokogiri::HTML(response.body).css('img[alt="唐揚げ"]')
    expect(images.map { |image| File.basename(image["src"]) }).to eq(names)
  end

  it "一覧・詳細・結果の写真は、押すと大きい写真を拡大表示するボタンにする" do
    photos = %w[first.png second.png].map do |name|
      Rack::Test::UploadedFile.new(Rails.root.join("public/icon.png"), "image/png", true, original_filename: name)
    end
    post event_entries_path(event.slug, category: "food"), params: { entry: { title: "唐揚げ", images: photos } }
    entry = event.entries.find_by!(title: "唐揚げ")
    create(:vote, entry: entry, comment: "おいしかった")
    zoom_buttons = lambda do |path|
      get path
      Nokogiri::HTML(response.body).css('main button[data-action="lightbox#open"]')
    end
    # 一覧と結果は小さいサムネイルを並べるので、拡大用には別の大きい写真を渡す
    expect_zoom_to_display_image = lambda do |button, name|
      expect(button["data-lightbox-src"]).to include("/representations/").and(end_with("/#{name}"))
      expect(URI(button["data-lightbox-src"]).path).not_to eq(URI(button.at_css("img")["src"]).path)
      expect(button["data-lightbox-alt"]).to eq("唐揚げ")
      # ボタンの読み上げ名は中の写真の alt より優先されるので、どの写真か分かるよう作品名を入れる
      expect(button["aria-label"]).to eq("「唐揚げ」の写真を拡大する")
    end

    # 一覧は先頭の写真だけを出す
    expect_zoom_to_display_image.call(zoom_buttons.call(event_entries_path(event.slug, category: "food")).sole, "first.png")

    # 詳細は全部の写真を横に並べ、表示している写真そのものを拡大する
    buttons = zoom_buttons.call(event_entry_path(event.slug, entry, category: "food"))
    expect(buttons.size).to eq(2)
    expect(buttons.map(&:parent).uniq.sole["class"]).to include("grid-cols-3")
    buttons.each { |button| expect(URI(button["data-lightbox-src"]).path).to eq(URI(button.at_css("img")["src"]).path) }
    expect(Nokogiri::HTML(response.body).at_css('dialog[data-lightbox-target="dialog"] img[data-lightbox-target="image"]')).to be_present

    # 結果のコメント欄は先頭の写真だけを出す（ランキングのサムネイルは小さいので拡大しない）
    event.closed!
    expect_zoom_to_display_image.call(zoom_buttons.call(event_results_path(event.slug, category: "food")).sole, "first.png")
  end

  it "詳細の写真が1枚だけなら、横に並べず横幅いっぱいに出す" do
    png = fixture_file_upload(Rails.root.join("public/icon.png"), "image/png")
    post event_entries_path(event.slug, category: "food"), params: { entry: { title: "唐揚げ", images: [ png ] } }

    get event_entry_path(event.slug, event.entries.find_by!(title: "唐揚げ"), category: "food")

    button = Nokogiri::HTML(response.body).css('main button[data-action="lightbox#open"]').sole
    expect(button.ancestors(".grid-cols-3")).to be_empty
    expect(button["class"]).to include("w-full")
  end

  it "拡大表示に渡す作品名は、Stimulus の params（値を JSON として読み直す）を使わず文字列のまま渡す" do
    png = fixture_file_upload(Rails.root.join("public/icon.png"), "image/png")
    post event_entries_path(event.slug, category: "food"), params: { entry: { title: "null", images: [ png ] } }

    get event_entries_path(event.slug, category: "food")

    button = Nokogiri::HTML(response.body).css('main button[data-action="lightbox#open"]').sole
    expect(button["data-lightbox-alt"]).to eq("null")
    expect(button.keys.grep(/-param\z/)).to be_empty
  end

  it "登録すると登録完了画面へ送る" do
    post event_entries_path(event.slug, category: "food"), params: { entry: { title: "唐揚げ" } }

    expect(response).to redirect_to event_entries_completions_path(event.slug, category: "food")
    follow_redirect!
    expect(response.body).to include("登録が完了しました")
    expect(Nokogiri::HTML(response.body).at_css("main a[href='#{mypage_path}']").text).to eq("マイページで登録内容を確認する")
  end

  it "読み込めないHEICが含まれる場合は登録しない" do
    png = fixture_file_upload(Rails.root.join("public/icon.png"), "image/png")
    damaged = Rack::Test::UploadedFile.new(StringIO.new("damaged camera file"), "image/heic", original_filename: "damaged.heic")

    expect {
      post event_entries_path(event.slug, category: "food"), params: { entry: { title: "唐揚げ", images: [ png, damaged ] } }
    }.not_to change(Entry, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("画像に読み込めないファイルが含まれています")
  end

  it "縮小版の URL に含まれる他人の画像の ID を送っても、自分のエントリーに添付しない" do
    png = fixture_file_upload(Rails.root.join("public/icon.png"), "image/png")
    post event_entries_path(event.slug, category: "food"), params: { entry: { title: "唐揚げ", images: [ png ] } }
    entry = event.entries.find_by!(title: "唐揚げ")

    sign_in(create(:user))
    get event_entry_path(event.slug, entry, category: "food")
    src = Nokogiri::HTML(response.body).css('img[alt="唐揚げ"]').sole["src"]
    signed_id = src[%r{/representations/redirect/([^/]+)/}, 1]

    expect {
      post event_entries_path(event.slug, category: "food"), params: { entry: { title: "盗用", images: [ signed_id ] } }
    }.not_to change(ActiveStorage::Attachment, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(event.entries.find_by(title: "盗用")).to be_nil
  end

  it "登録フォームの作品名ラベルに何の名前かを添える" do
    get new_event_entry_path(event.slug, category: "food")

    expect(response.body).to include("作品名（食べ物の名前）", "1枚5MBまで、最大5枚")
    input = Nokogiri::HTML(response.body).at_css('input[type="file"][name="entry[images][]"][multiple]')
    expect(input["accept"]).to include(".heic", ".heif")
  end

  it "作品名が空なら登録できず、フォームに戻す" do
    create(:entry, event: event, category: food, user: user, title: "唐揚げ")

    post event_entries_path(event.slug, category: "food"), params: { entry: { title: "" } }

    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include("作品名を入力してください").and include("唐揚げ")
  end

  it "部門選択にはLT王を並べない" do
    create(:category, category_name: :talk)

    get event_entries_categories_path(event.slug)

    expect(response.body).to include(new_event_entry_path(event.slug, category: "food"))
    expect(response.body).not_to include(new_event_entry_path(event.slug, category: "talk"))
  end

  it "登録済みの作品を出す" do
    create(:entry, event: event, category: food, user: user, title: "唐揚げ")

    get new_event_entry_path(event.slug, category: "food")

    expect(response.body).to include("登録済みの作品").and include("唐揚げ")
  end

  it "受付前は登録できない" do
    event.preparing!

    expect {
      post event_entries_path(event.slug, category: "food"), params: { entry: { title: "唐揚げ" } }
    }.not_to change(Entry, :count)
  end

  it "LT王の部門は扱わない" do
    create(:category, category_name: :talk)

    get new_event_entry_path(event.slug, category: "talk")

    expect(response).to have_http_status(:not_found)
  end

  it "未知の部門名は見つからない" do
    get new_event_entry_path(event.slug, category: "beer")

    expect(response).to have_http_status(:not_found)
  end

  describe "登録済みの作品の編集" do
    let(:entry) { create(:entry, event: event, category: food, user: user, title: "唐揚げ", description: "しょうゆ味") }
    let(:entry_path) { event_entry_path(event.slug, entry, category: "food") }
    let(:edit_path) { edit_event_entry_path(event.slug, entry, category: "food") }

    before do
      entry.images.attach(io: StringIO.new(Rails.root.join("public/icon.png").binread), filename: "original.png")
    end

    it "登録内容をフォームに表示し、作品名と説明を更新しても画像と投票を保持する" do
      vote = create(:vote, entry: entry, comment: "おいしかった")
      original = entry.images.attachments.sole

      get edit_path
      expect(response).to have_http_status(:ok)
      form = Nokogiri::HTML(response.body).at_css("main form")
      expect(form["action"]).to eq(entry_path)
      expect(form.at_css('input[name="_method"]')["value"]).to eq("patch")
      expect(form.at_css('input[name="entry[title]"]')["value"]).to eq("唐揚げ")
      expect(form.at_css('textarea[name="entry[description]"]').text.strip).to eq("しょうゆ味")
      expect(form.at_css('img[alt="登録済みの画像 1"]')["src"]).to end_with("/original.png")

      patch entry_path, params: { entry: { title: "塩唐揚げ", description: "塩味" } }

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(entry_path)
      expect(entry.reload).to have_attributes(title: "塩唐揚げ", description: "塩味")
      expect(entry.images.attachments).to eq([ original ])
      expect(entry.votes).to contain_exactly(vote)
    end

    it "登録済みの画像を差し替え、選んだ画像をサムネイルにする" do
      png = Rails.root.join("public/icon.png")
      photos = %w[first.png second.png].map { |name| Rack::Test::UploadedFile.new(png, "image/png", true, original_filename: name) }

      patch entry_path, params: { entry: { images: photos }, thumbnail_index: "1" }

      expect(response).to redirect_to(entry_path)
      expect(entry.reload.images.sort_by(&:id).map { |image| image.filename.to_s }).to eq(%w[second.png first.png])
    end

    it "既存の画像IDが送られた場合は更新せず、入力内容と登録済みの画像を編集画面に出す" do
      other_entry = create(:entry, event: event, category: food)
      other_entry.images.attach(io: StringIO.new(Rails.root.join("public/icon.png").binread), filename: "other.png")
      original = entry.images.attachments.sole

      expect {
        patch entry_path, params: { entry: { title: "修正した名前", images: [ other_entry.images.blobs.sole.signed_id ] } }
      }.not_to change(ActiveStorage::Attachment, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("画像に読み込めないファイルが含まれています", "修正した名前", "/original.png")
      expect(entry.reload.title).to eq("唐揚げ")
      expect(entry.images.attachments).to eq([ original ])
    end

    it "画像を保存できなかった場合は作品名と元の画像を保持する" do
      original = entry.images.blobs.sole
      png = Rails.root.join("public/icon.png")
      photos = %w[first.png second.png].map { |name| Rack::Test::UploadedFile.new(png, "image/png", true, original_filename: name) }
      service = original.service
      uploaded_keys = []
      allow(service).to receive(:upload).and_wrap_original do |upload, key, io, **options|
        raise Errno::ENOSPC if uploaded_keys.any?

        upload.call(key, io, **options)
        uploaded_keys << key
      end

      expect {
        patch entry_path, params: { entry: { title: "変更", images: photos } }
      }.not_to change(ActiveStorage::Blob, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("画像を保存できませんでした")
      expect(entry.reload.title).to eq("唐揚げ")
      expect(entry.images.blobs).to eq([ original ])
      expect(original.download).to eq(png.binread)
      expect(service.exist?(uploaded_keys.sole)).to be(false)
    end

    it "他の参加者が登録した作品は編集できない" do
      sign_in(create(:user))

      get edit_path
      expect(response).to have_http_status(:not_found)

      patch entry_path, params: { entry: { title: "変更" } }
      expect(response).to have_http_status(:not_found)
      expect(entry.reload.title).to eq("唐揚げ")
    end

    it "結果公開後は本人でも編集できない" do
      event.closed!

      get entry_path
      expect(Nokogiri::HTML(response.body).at_css("main a[href='#{edit_path}']")).to be_nil

      patch entry_path, params: { entry: { title: "変更" } }
      expect(response).to redirect_to(event_path(event.slug))
      expect(entry.reload.title).to eq("唐揚げ")
    end
  end
end

RSpec.describe "エントリー画像の直接アップロード", type: :request do
  let(:contents) { "test" }
  let(:blob_attributes) do
    { filename: "test.txt", byte_size: contents.bytesize,
      checksum: Digest::MD5.base64digest(contents), content_type: "text/plain" }
  end

  it "アップロード用のURLを発行しない" do
    expect {
      post rails_direct_uploads_path, params: { blob: blob_attributes }, as: :json
    }.not_to change(ActiveStorage::Blob, :count)
    expect(response).to have_http_status(:not_found)
  end

  it "発行済みのURLを使ったファイルの保存も拒否する" do
    blob = ActiveStorage::Blob.create_before_direct_upload!(**blob_attributes)
    url = ActiveStorage::Current.set(url_options: { host: "www.example.com" }) do
      blob.service_url_for_direct_upload
    end

    put url, params: contents, headers: blob.service_headers_for_direct_upload

    expect(response).to have_http_status(:not_found)
    expect(blob.service.exist?(blob.key)).to be(false)
  end
end
