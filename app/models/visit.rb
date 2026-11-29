class Visit < ApplicationRecord
  include Moderatable
  include Reactable

  belongs_to :user
  belongs_to :restaurant

  MAX_PHOTOS = 5
  MAX_PHOTOS_PER_USER = 100

  # Uniquement des images réencodées par PhotoFile (voir PhotoBatch). Les fichiers sont
  # supprimés par PurgePhotoJob (config/initializers/photo_purge.rb).
  has_many_attached :photos, dependent: false do |attachable|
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

  # Personne ne réagit à sa propre visite.
  def accepts_reaction_from?(user)
    super && user != self.user
  end

  def self.photo_variants
    reflect_on_attachment(:photos).named_variants
  end

  # Enregistre la visite avec ses photos (fichiers reçus).
  def submit(new_photos: [])
    return false if invalid?

    with_stored(new_photos) do |blobs|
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

    revised = with_stored(new_photos, kept: kept.(photos_attachments).size) do |blobs|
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
  # elle ne l'est pas, les photos sont supprimées. Les limites sont vérifiées avant ce
  # travail, puis à l'enregistrement, le compte étant verrouillé.
  def with_stored(files, kept: 0, &save)
    batch = PhotoBatch.new(files)
    error = (limit_exceeded(kept + files.size) if files.any?) || batch.store
    if error
      add_photo_error(error)
      return false
    end

    saved = batch.blobs.any? ? user.with_lock { save.call(batch.blobs) } : save.call([])
  ensure
    batch.discard unless saved
  end

  def acceptable_photos
    change = attachment_changes["photos"]
    return unless change.is_a?(ActiveStorage::Attached::Changes::CreateMany)

    error = limit_exceeded(change.attachments.size) if change.attachments.any?(&:new_record?)
    add_photo_error(error) if error
    add_photo_error(:invalid_image) unless change.blobs.all? { |blob| PhotoBatch.sanitized?(blob) }
  end

  # Clé d'erreur si la visite ne peut pas avoir autant de photos.
  def limit_exceeded(count)
    return :too_many if count > MAX_PHOTOS

    others = ActiveStorage::Attachment.where(record_type: "Visit", record_id: user.visits.where.not(id: id).select(:id)).count
    :quota if others + count > MAX_PHOTOS_PER_USER
  end

  def add_photo_error(key)
    errors.add(:photos, key, count: key == :quota ? MAX_PHOTOS_PER_USER : MAX_PHOTOS)
  end
end
