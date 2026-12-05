require "digest"
require "tempfile"
require "tmpdir"
require "zip"

# 停止時の退避用に、primary DB と Active Storage のファイルを 1 つの zip にまとめる（backup:zip）。
# zip の中身:
#   db/<DB ファイル名>                        primary DB の複製
#   active_storage/<サービス名>/<キーのパス>   Active Storage のファイル（サービスの root からの相対パス）
class BackupArchive
  class Error < StandardError; end

  attr_reader :path, :database_path, :blob_count

  def self.default_path(now = Time.current)
    Rails.root.join("storage/backups/tokyu-vote-app-#{Rails.env}-#{now.strftime('%Y%m%d-%H%M%S')}.zip")
  end

  def initialize(path)
    @path = Rails.root.join(path.to_s)
    @database_path = Rails.root.join(primary_db_config.database)
    @blob_count = 0
  end

  def create!
    raise Error, "#{path} はすでにあります。別の出力先を指定してください" if path.exist?

    FileUtils.mkdir_p(path.dirname)
    Dir.mktmpdir("backup-zip-") do |dir|
      db_copy = File.join(dir, database_path.basename)
      copy_database(db_copy)

      Tempfile.create([ ".backup-zip-", ".zip" ], path.dirname) do |temp|
        Zip::OutputStream.open(temp.path) do |zip|
          zip.put_next_entry("db/#{database_path.basename}")
          IO.copy_stream(db_copy, zip)
          BackupBlobs.each(db_copy) { |blob| add_blob(zip, blob) }
        end
        temp.fsync
        # rename と違い、先に作成された同名のバックアップを上書きしない。
        File.link(temp.path, path)
      end
    end
    self
  rescue Errno::EEXIST
    raise Error, "#{path} はすでにあります。別の出力先を指定してください"
  rescue BackupBlobs::Error, SQLite3::Exception, SystemCallError, Zip::Error => e
    raise Error, "バックアップを作れません: #{e.message}"
  end

  private

  def primary_db_config
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: "primary")
  end

  # 稼働中の DB をそのまま cp すると書き込み途中や WAL に残った分が欠けるため、
  # SQLite のオンラインバックアップ API で、コミット済みの整合した状態を複製する
  def copy_database(dest)
    raise Error, "DB ファイルがありません: #{database_path}" unless database_path.exist?

    SQLite3::Database.new(database_path.to_s, readonly: true) do |source|
      source.busy_timeout = 5000
      SQLite3::Database.new(dest) do |copy|
        backup = SQLite3::Backup.new(copy, "main", source, "main")
        result = backup.step(-1)
        backup.finish
        raise Error, "DB の複製に失敗しました（SQLite の結果コード: #{result}）" unless result == SQLite3::Constants::ErrorCode::DONE

        # WAL モードのまま複製すると開くたびに -wal ファイルが作られるため、単体で扱える形にしておく
        copy.execute("PRAGMA journal_mode = DELETE")
      end
    end
  end

  def add_blob(zip, blob)
    raise Error, "ファイルが見つからない blob: #{blob.key}" unless blob.path.file?

    checksum = Digest::MD5.new
    size = 0
    zip.put_next_entry(blob.zip_path)
    blob.path.open("rb") do |file|
      while (chunk = file.read(64.kilobytes))
        zip.write(chunk)
        checksum.update(chunk)
        size += chunk.bytesize
      end
    end

    unless size == blob.byte_size && checksum.base64digest == blob.checksum
      raise Error, "checksum が一致しない blob: #{blob.key}"
    end

    @blob_count += 1
  rescue Errno::ENOENT
    raise Error, "ファイルが見つからない blob: #{blob.key}"
  end
end
