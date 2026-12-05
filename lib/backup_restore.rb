require "digest"
require "tmpdir"
require "zip"
require "zlib"

# backup:zip の zip を、今の環境の primary DB と Active Storage（Disk）へ戻す（backup:restore）。
# zip の中身は BackupArchive と同じ:
#   db/<DB ファイル名>                        今の環境の primary DB の場所へ置く
#   active_storage/<サービス名>/<キーのパス>   その Disk サービスの root へ置く
class BackupRestore
  class Error < StandardError; end
  class RollbackError < Error; end

  attr_reader :path, :database_path, :blob_count

  def initialize(path)
    @path = Rails.root.join(path.to_s)
    @database_path = Rails.root.join(primary_db_config.database)
    @blob_count = 0
  end

  def restore!
    ensure_environment!
    raise Error, "zip がありません: #{path}" unless path.file?

    staging = {}
    with_restore_lock do
      db_temp = staging_directory(staging, database_path.dirname).join("database.sqlite3")
      files = Zip::File.open(path.to_s) do |zip|
        db_entry, storage_entries = read_entries(zip)
        ensure_can_replace_database!
        prepare_database(db_entry, db_temp)
        prepare_storage(db_temp, storage_entries, staging)
      end
      Thread.handle_interrupt(SignalException => :never) { install!(db_temp, files) }
      @blob_count = files.size
    end
    self
  rescue RollbackError => e
    saved_paths = staging.values.join(", ")
    staging.clear # 自動で戻せなかったファイルを手動復旧用に残す。
    raise Error, "#{e.message}。退避先: #{saved_paths}"
  rescue BackupBlobs::Error, SQLite3::Exception, SystemCallError, Zip::Error => e
    raise Error, "復元できません: #{e.message}"
  ensure
    FileUtils.rm_rf(staging.values) if staging
  end

  private

  def with_restore_lock
    FileUtils.mkdir_p(database_path.dirname)
    File.open("#{database_path}.restore.lock", File::RDWR | File::CREAT, 0o600) do |lock|
      unless lock.flock(File::LOCK_EX | File::LOCK_NB)
        raise Error, "別の backup:restore が実行中です: #{database_path}"
      end

      yield
    end
  end

  def staging_directory(staging, root)
    staging[root] ||= begin
      FileUtils.mkdir_p(root)
      Pathname(Dir.mktmpdir(".backup-restore-", root))
    end
  end

  def primary_db_config
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: "primary")
  end

  def ensure_environment!
    return if Rails.env.local? || ENV["ALLOW_BACKUP_RESTORE"] == "1"

    raise Error, "development と test 以外では実行できません（実行する場合は ALLOW_BACKUP_RESTORE=1）"
  end

  def force?
    ENV["FORCE"] == "1"
  end

  def ensure_can_replace_database!
    return if force?
    return unless database_path.file?

    if destination_has_rows?
      raise Error, "戻し先の DB にデータがあります（#{database_path}）。上書きするときは FORCE=1 を付けてください"
    end
  rescue SQLite3::Exception
    raise Error, "戻し先の DB を読めません（#{database_path}）。上書きするときは FORCE=1 を付けてください"
  end

  def destination_has_rows?
    SQLite3::Database.open(database_path.to_s, readonly: true) do |db|
      db.busy_timeout = 5000
      db.results_as_hash = false
      tables = db.execute("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'").flatten
      ignored = %w[schema_migrations ar_internal_metadata]
      (tables - ignored).any? { |table| db.get_first_value("SELECT 1 FROM #{quote_identifier(table)} LIMIT 1") }
    end
  end

  def quote_identifier(name)
    raise Error, "戻し先の DB に想定外のテーブルがあります: #{name}" unless name.match?(/\A[A-Za-z_][A-Za-z0-9_]*\z/)

    "\"#{name}\""
  end

  def read_entries(zip)
    db_entries = []
    storage_entries = {}

    zip.each do |entry|
      parts = safe_parts!(entry.name)
      if entry.directory?
        raise Error, "想定外のエントリです: #{entry.name}" unless parts.first.in?(%w[db active_storage])

        next
      end
      raise Error, "想定外のエントリです: #{entry.name}" unless entry.file?

      if parts.first == "db" && parts.size == 2
        db_entries << entry
      elsif parts.first == "active_storage" && parts.size >= 3
        storage_entries[entry.name] = entry
      else
        raise Error, "想定外のエントリです: #{entry.name}"
      end
    end

    raise Error, "zip に DB ファイルがありません" if db_entries.empty?
    raise Error, "zip の DB ファイルが複数あります" if db_entries.size > 1

    [ db_entries.first, storage_entries ]
  end

  # `..` や絶対パスは、cleanpath したあとに消えて見えることがある（active_storage/test/../../x など）
  def safe_parts!(name)
    text = name.to_s
    if text.empty? || text.include?("\\") || text.include?("\0") || absolute_entry?(text)
      raise Error, "想定外のエントリです: #{text}"
    end

    parts = text.delete_suffix("/").split("/")
    if parts.empty? || parts.any? { |part| part.empty? || part == "." || part == ".." }
      raise Error, "想定外のエントリです: #{text}"
    end
    parts
  rescue ArgumentError, Encoding::CompatibilityError
    raise Error, "想定外のエントリです: #{name}"
  end

  def absolute_entry?(text)
    text.start_with?("/") || text.match?(/\A[A-Za-z]:/) || Pathname.new(text).absolute?
  end

  def prepare_database(entry, temp)
    extract_file(entry, temp, limit: entry.size + 1)
    # SQLite の integrity_check は構造の検査なので、展開したバイト列は ZIP の CRC でも検証する。
    crc = 0
    temp.open("rb") do |file|
      while (chunk = file.read(64.kilobytes))
        crc = Zlib.crc32(chunk, crc)
      end
    end
    unless temp.size == entry.size && crc == entry.crc
      raise Error, "zip 内の DB のサイズまたは CRC が一致しません"
    end

    check_integrity!(temp)
  end

  def prepare_storage(db_temp, storage_entries, staging)
    files = []
    BackupBlobs.each(db_temp) do |blob|
      entry = storage_entries[blob.zip_path]
      raise Error, "ファイルが見つからない blob: #{blob.key}" unless entry

      temp = staging_directory(staging, blob.root).join("image-#{files.size}")
      extract_file(entry, temp, limit: blob.byte_size + 1)
      unless temp.size == blob.byte_size && Digest::MD5.file(temp).base64digest == blob.checksum
        raise Error, "checksum が一致しない blob: #{blob.key}"
      end

      files << [ temp, blob.path ]
    end
    files
  end

  def extract_file(entry, dest, limit:)
    entry.get_input_stream do |input|
      File.open(dest, "wb") do |output|
        IO.copy_stream(input, output, limit)
        output.fsync
      end
    end
  end

  def check_integrity!(db_file)
    result = SQLite3::Database.open(db_file.to_s, readonly: true) do |db|
      db.busy_timeout = 5000
      db.get_first_value("PRAGMA integrity_check")
    end
    raise Error, "DB の integrity_check が通りません: #{result}" unless result == "ok"
  end

  # 画像の取り付けや DB の rename に失敗した場合は、上書き済みの画像と WAL/SHM を戻す。
  # DB 本体の rename を最後に行い、成功するまで元の DB 本体を保持する。
  def install!(db_temp, files)
    changes = []
    pool = ActiveRecord::Base.connection_pool
    pool.disconnect!
    pool.schema_cache.clear!

    files.each do |temp, dest|
      FileUtils.mkdir_p(dest.dirname)
      original = dest.exist? ? temp.sub_ext(".original") : nil
      File.link(dest, original) if original
      changes << [ dest, original ]
      File.rename(temp, dest)
    end

    %w[wal shm].each do |suffix|
      sidecar = Pathname("#{database_path}-#{suffix}")
      next unless sidecar.exist?

      original = db_temp.dirname.join("database-#{suffix}.original")
      changes << [ sidecar, original ]
      File.rename(sidecar, original)
    end

    File.rename(db_temp, database_path)
  rescue StandardError, SignalException
    roll_back(changes)
    raise
  end

  def roll_back(changes)
    errors = changes.reverse_each.filter_map do |dest, original|
      if original
        File.rename(original, dest) if original.exist?
      else
        File.unlink(dest) if dest.exist?
      end
      nil
    rescue SystemCallError => e
      "#{original ? "#{original} → " : ""}#{dest}: #{e.message}"
    end
    if errors.any?
      raise RollbackError, "元に戻せなかったファイルがあります: #{errors.join(', ')}"
    end
  end
end
