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

  def self.photo_variants
    reflect_on_attachment(:photos).named_variants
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

  private

  def acceptable_photos
    change = attachment_changes["photos"]
    return unless change.is_a?(ActiveStorage::Attached::Changes::CreateMany)

    errors.add(:photos, :too_many, count: MAX_PHOTOS) if change.attachments.size > MAX_PHOTOS
    errors.add(:photos, :invalid_image) unless change.blobs.all? { |blob| PhotoBatch.sanitized?(blob) }
  end
end
