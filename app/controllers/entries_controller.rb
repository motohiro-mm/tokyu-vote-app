class EntriesController < ApplicationController
  include EventScoped

  before_action :set_category, except: :categories
  before_action :require_open_event, only: [ :new, :create, :edit, :update ]
  before_action :set_owned_entry, only: [ :edit, :update ]

  def categories
    @categories = Category.for_entries.order(:id)
  end

  def index
    @entries = @event.entries.where(category: @category).includes(:user).with_attached_images.order(:id)
    @voted_entries = Vote.cast_by(current_user, @event, @category).includes(entry: :user).map(&:entry)
    @voted_entry_ids = @voted_entries.map(&:id)
    @remaining_votes = Vote.remaining_for(current_user, @event, @category)
  end

  def show
    @entry = @event.entries.where(category: @category).with_attached_images.find(params[:id])
    @vote = Vote.new(entry: @entry)
    @cast_vote = current_user.votes.find_by(entry: @entry)
    @remaining_votes = Vote.remaining_for(current_user, @event, @category)
  end

  def new
    @entry = @event.entries.build(category: @category)
    @my_entries = my_entries
  end

  def create
    @entry = @event.entries.build(category: @category, user: current_user)

    if save_entry
      redirect_to event_entries_completions_path(@event.slug, category: @category.category_name)
    else
      @my_entries = my_entries
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    if save_entry
      redirect_to event_entry_path(@event.slug, @entry, category: @category.category_name),
                  notice: t(".success"), status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def completions; end

  private

  def save_entry
    attributes = entry_params
    images = Array(attributes.delete(:images))
    # Active Storage は文字列を blob の signed_id として添付するため、アップロードされたファイルだけを渡す
    uploads = thumbnail_first(images.grep(ActionDispatch::Http::UploadedFile))
    blobs = uploads.map do |upload|
      ActiveStorage::Blob.build_after_unfurling(io: upload.open, filename: upload.original_filename,
                                               content_type: upload.content_type, record: @entry)
    end

    Entry.transaction do
      # ロック後に古い添付を読み直し、同時に送られた画像が混ざらないようにする
      @entry.lock! if @entry.persisted?
      @entry.assign_attributes(attributes)
      @entry.images = blobs if images.any?

      if @entry.valid? && image_uploads_valid?(images, uploads) && @entry.save
        upload_images(blobs, uploads)
        true
      end
    end
  end

  def upload_images(blobs, uploads)
    # Active Storage の標準の after_commit アップロードより先に画像を保存し、失敗時は旧画像との関連も戻す
    blobs.zip(uploads).each { |blob, upload| blob.upload_without_unfurling(upload.open) }
  rescue ActiveStorage::IntegrityError, IOError, SystemCallError => error
    Rails.error.report(error)
    blobs.each(&:delete)
    @entry.errors.add(:images, :upload_failed)
    raise ActiveRecord::Rollback
  end

  # 投票一覧は先頭の画像をサムネにし、添付は渡した順に保存されるため、選ばれた画像を先頭に移す
  def thumbnail_first(images)
    index = params[:thumbnail_index].to_s.to_i
    return images unless index.between?(1, images.size - 1)

    images.dup.tap { |list| list.unshift(list.delete_at(index)) }
  end

  # フォームはファイルしか送らない（include_hidden: false）ので、ファイル以外が混ざっていれば読み込めないものとして断る
  def image_uploads_valid?(images, uploads)
    return true if uploads.size == images.size && uploads.all? { |upload| ImageProcessing::Vips.valid_image?(upload) }

    @entry.errors.add(:images, :undecodable)
    false
  end

  def my_entries
    @event.entries.where(category: @category, user: current_user).order(:id)
  end

  def set_owned_entry
    @entry = current_user.entries.where(event: @event, category: @category).with_attached_images.find(params[:id])
    @saved_images = @entry.display_images(:thumbnail)
  end

  def set_category
    @category = Category.for_entries.find_by_name!(params[:category])
  end

  def entry_params
    params.expect(entry: [ :title, :description, images: [] ])
  end
end
