class Visit < ApplicationRecord
  include Moderatable

  belongs_to :user
  belongs_to :restaurant
  has_many :reactions, as: :reactable, dependent: :destroy

  MAX_PHOTOS = 5

  # Uniquement des images réencodées par PhotoFile (voir PhotoBatch).
  has_many_attached :photos do |attachable|
    variant_options = { format: :webp, saver: { strip: true, quality: 80 } }
    attachable.variant :thumb, resize_to_limit: [ 400, 400 ], **variant_options
    attachable.variant :medium, resize_to_limit: [ 1200, 1200 ], **variant_options
  end

  # Les formulaires envoient des fins de ligne CRLF, que la limite compterait double.
  normalizes :comment, with: ->(comment) { comment.gsub("\r\n", "\n").strip.presence }

  validates :has_speculoos, inclusion: { in: [ true, false ] }
  validates :comment, length: { maximum: 1000 }, allow_blank: true

  validate :acceptable_photos

  scope :recent, -> { order(created_at: :desc) }

  # Une visite validée n'est publique que si son restaurant l'est aussi.
  def self.published
    moderated.where(restaurant_id: Restaurant.published.select(:id))
  end

  def published?
    moderated? && restaurant.moderated?
  end

  def self.photo_variants
    reflect_on_attachment(:photos).named_variants
  end

  # Enregistre la visite avec ses photos (fichiers reçus).
  def submit(new_photos: [])
    return false if invalid?

    with_stored(new_photos, room: MAX_PHOTOS) do |blobs|
      self.photos = blobs
      save
    end
  end

  # Modification par l'auteur : tout changement, photos comprises, renvoie la visite en
  # modération. Les photos non citées dans removed_photo_ids sont gardées. Le verrou évite
  # qu'une validation simultanée publie un contenu jamais relu.
  def revise(attributes, new_photos: [], removed_photo_ids: [])
    removed_ids = removed_photo_ids.map(&:to_s)
    kept = ->(photos) { photos.reject { |photo| removed_ids.include?(photo.id.to_s) } }

    revised = with_stored(new_photos, room: MAX_PHOTOS - kept.(photos_attachments).size) do |blobs|
      with_lock do
        assign_attributes(attributes)
        remaining = kept.(photos_attachments)
        self.photos = remaining.map(&:blob) + blobs if blobs.any? || remaining.size < photos_attachments.size
        assign_attributes(moderated: false, rejected_at: nil) if changed? || attachment_changes.any?
        save
      end
    end
    assign_attributes(attributes) unless revised # pour réafficher la saisie
    revised
  end

  # Dans l'ordre d'ajout.
  def ordered_photos
    photos_attachments.select(&:persisted?).sort_by(&:id)
  end

  private

  # Stocke les photos, hors transaction, puis rend la main pour enregistrer la visite. Si
  # elle ne l'est pas, les photos sont supprimées.
  def with_stored(files, room:)
    batch = PhotoBatch.new(files)
    error = files.size > room ? :too_many : batch.store
    if error
      errors.add(:photos, error, count: MAX_PHOTOS)
      return false
    end

    saved = yield batch.blobs
  ensure
    batch.discard unless saved
  end

  def acceptable_photos
    change = attachment_changes["photos"]
    return unless change.is_a?(ActiveStorage::Attached::Changes::CreateMany)

    errors.add(:photos, :too_many, count: MAX_PHOTOS) if change.attachments.size > MAX_PHOTOS
    errors.add(:photos, :invalid_image) unless change.blobs.all? { |blob| PhotoBatch.sanitized?(blob) }
  end
end
