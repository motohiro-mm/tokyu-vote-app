# 結果を静的な HTML に書き出す（lib/archive_export.rb）。
# 状態の変更（終了にするとアーカイブへ転送する）とは別の操作にし、結果公開中なら何度でも書き出し直せるようにする
class Admin::ArchivesController < Admin::BaseController
  def create
    event = Event.find(params[:event_id])
    archive = ArchiveExport.new(event).export!
    redirect_to admin_event_path(event),
                notice: "HTML を書き出しました（#{archive.page_count} ページ・画像 #{archive.image_count} 件）。"
  rescue ArchiveExport::Error => e
    redirect_to admin_event_path(event), alert: e.message
  end
end
