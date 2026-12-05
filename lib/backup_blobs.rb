# zip の DB と、そこから参照される Disk サービスのファイルを対応づける。
class BackupBlobs
  class Error < StandardError; end

  attr_reader :key, :root, :path, :zip_path, :checksum, :byte_size

  def self.each(database_path)
    SQLite3::Database.open(database_path.to_s, readonly: true) do |db|
      db.query("SELECT key, service_name, checksum, byte_size FROM active_storage_blobs") do |rows|
        rows.each { |row| yield new(*row) }
      end
    end
  end

  def initialize(key, service_name, checksum, byte_size)
    @key = key
    @checksum = checksum
    @byte_size = byte_size
    unless key.is_a?(String) && key.match?(/\A[a-zA-Z0-9_-]{4,}\z/)
      raise Error, "Active Storage のキーが不正です: #{key.inspect}"
    end

    service = ActiveStorage::Blob.services.fetch(service_name)
    unless service.is_a?(ActiveStorage::Service::DiskService)
      raise Error, "Disk 以外の Active Storage サービスです: #{service_name}"
    end

    @root = Pathname(service.root).expand_path
    @path = Pathname(service.path_for(key))
    relative = path.relative_path_from(root)
    current = root
    relative.each_filename do |part|
      current = current.join(part)
      raise Error, "Active Storage にシンボリックリンクがあります: #{current}" if current.symlink?
    end
    @zip_path = "active_storage/#{service_name}/#{relative}"
  rescue KeyError
    raise Error, "Active Storage のサービスが見つかりません: #{service_name}"
  end
end
