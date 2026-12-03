require "rails_helper"

RSpec.describe "結果の HTML 書き出し（管理画面）", type: :request do
  let(:admin) { create(:user, :admin) }
  let(:event) { create(:event, status: :closed, slug: "17") }
  let(:root) { Pathname(Dir.mktmpdir) }

  before do
    %i[food drink talk].each { |name| create(:category, category_name: name) }
    allow(ArchiveExport).to receive(:default_root).and_return(root)
  end

  after { FileUtils.rm_rf(root) }

  it "結果公開中の回は、イベント詳細から状態を変えずに書き出せる" do
    sign_in(admin)

    get admin_event_path(event)
    expect(response.parsed_body.at_css("#archive")).to be_present
    expect(response.body).to include("前回の書き出し: まだありません")

    post admin_event_archive_path(event)

    expect(response).to redirect_to admin_event_path(event)
    expect(flash[:notice]).to include("HTML を書き出しました")
    expect(root.join("17/index.html")).to be_file
    expect(event.reload).to be_closed

    get admin_event_path(event)
    expect(response.body).not_to include("前回の書き出し: まだありません")
  end

  it "結果を公開していない回では書き出しの欄を出さず、送られても書き出さない" do
    event.update!(status: :counting)
    sign_in(admin)

    get admin_event_path(event)
    expect(response.parsed_body.at_css("#archive")).to be_nil

    post admin_event_archive_path(event)

    expect(response).to redirect_to admin_event_path(event)
    expect(flash[:alert]).to include("結果を公開していない")
    expect(root.join("17")).not_to exist
  end

  it "一般ユーザーは書き出せない" do
    sign_in(create(:user))

    post admin_event_archive_path(event)

    expect(response).to redirect_to root_path
    expect(root.join("17")).not_to exist
  end
end
