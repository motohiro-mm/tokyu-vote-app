# 結果を公開した回を静的な HTML として storage/archives/<slug>/ に書き出す（lib/archive_export.rb）。
# 書き出したフォルダは Cloudflare Workers の静的配信で /archives/<slug>/ として公開する。
namespace :export do
  desc "結果を公開した回を静的な HTML として storage/archives/<slug>/ に書き出す（export:archive[slug]）"
  task :archive, [ :slug ] => [ :environment, "tailwindcss:build" ] do |_task, args|
    abort "イベントの slug を指定してください（例: bin/rails \"export:archive[17]\"）" if args[:slug].blank?

    archive = ArchiveExport.for_slug(args[:slug]).export!

    puts "書き出しました: #{archive.dir}"
    puts "  ページ: #{archive.page_count} 件"
    puts "  画像: #{archive.image_count} 件"
  rescue ArchiveExport::Error => e
    abort e.message
  end
end
