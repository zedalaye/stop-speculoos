class Visit < ApplicationRecord
  belongs_to :user
  belongs_to :restaurant
  has_many :reactions, as: :reactable, dependent: :destroy

  MAX_PHOTOS = 5

  # libvips applique l'orientation EXIF puis la variante est réencodée sans aucune
  # métadonnée (EXIF, position GPS, XMP). Ne jamais publier l'original.
  has_many_attached :photos do |attachable|
    variant_options = { format: :webp, saver: { strip: true, quality: 80 } }
    attachable.variant :thumb, resize_to_limit: [ 200, 200 ], **variant_options
    attachable.variant :medium, resize_to_limit: [ 800, 600 ], **variant_options
  end

  # Les formulaires envoient des fins de ligne CRLF, que la limite compterait double.
  normalizes :comment, with: ->(comment) { comment.gsub("\r\n", "\n").strip.presence }

  validates :has_speculoos, inclusion: { in: [ true, false ] }
  validates :comment, length: { maximum: 1000 }, allow_blank: true

  validate :acceptable_photos

  scope :moderated, -> { where(moderated: true) }
  scope :pending_moderation, -> { where(moderated: false, rejected_at: nil) }
  scope :recent, -> { order(created_at: :desc) }

  # Une visite non validée n'est visible que de son auteur et des admins.
  scope :visible_to, ->(user) {
    if user.nil?
      moderated
    elsif user.admin?
      all
    else
      moderated.or(where(user: user))
    end
  }

  def status
    if moderated?
      :approved
    elsif rejected?
      :rejected
    else
      :pending
    end
  end

  def rejected?
    rejected_at.present?
  end

  def approve!
    update!(moderated: true, rejected_at: nil)
  end

  def reject!
    update!(moderated: false, rejected_at: Time.current)
  end

  # Modification par l'auteur : tout changement renvoie la visite en modération.
  # Le verrou évite qu'une validation simultanée publie un contenu jamais relu.
  def revise(attributes)
    with_lock do
      assign_attributes(attributes)
      assign_attributes(moderated: false, rejected_at: nil) if changed? || attachment_changes.any?
      save
    end
  end

  # Identifie le contenu relu par un admin (change à chaque modification).
  def review_version
    updated_at.utc.iso8601(6)
  end

  private

  # Ne relit que les photos ajoutées : les autres l'ont été à leur ajout.
  def acceptable_photos
    change = attachment_changes["photos"]
    return unless change.is_a?(ActiveStorage::Attached::Changes::CreateMany)

    if change.attachments.size > MAX_PHOTOS
      errors.add(:photos, :too_many, count: MAX_PHOTOS)
      return
    end

    change.attachments.reject(&:persisted?).each do |attachment|
      blob = attachment.blob
      upload = change.pending_uploads.find { |pending| pending.blob.equal?(blob) }
      source = upload && !upload.attachable.is_a?(String) ? upload.attachable : blob

      error = PhotoCheck.new(source, content_type: blob.content_type).error
      errors.add(:photos, error) if error
    end
  end
end
