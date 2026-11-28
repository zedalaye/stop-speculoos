class Visit < ApplicationRecord
  belongs_to :user
  belongs_to :restaurant
  has_many :reactions, as: :reactable, dependent: :destroy

  has_many_attached :photos do |attachable|
    attachable.variant :thumb, resize_to_limit: [ 200, 200 ]
    attachable.variant :medium, resize_to_limit: [ 800, 600 ]
  end

  # Les formulaires envoient des fins de ligne CRLF, que la limite compterait double.
  normalizes :comment, with: ->(comment) { comment.gsub("\r\n", "\n").strip.presence }

  validates :has_speculoos, inclusion: { in: [ true, false ] }
  validates :comment, length: { maximum: 1000 }, allow_blank: true

  # Custom validation for photos (ActiveStorage validators need to be custom in Rails 8)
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
      assign_attributes(moderated: false, rejected_at: nil) if changed?
      save
    end
  end

  # Identifie le contenu relu par un admin (change à chaque modification).
  def review_version
    updated_at.utc.iso8601(6)
  end

  private

  def acceptable_photos
    return unless photos.attached?

    if photos.count > 5
      errors.add(:photos, "maximum 5 photos allowed")
    end

    photos.each do |photo|
      unless photo.content_type.in?(%w[image/png image/jpg image/jpeg image/webp])
        errors.add(:photos, "must be a PNG, JPG, JPEG or WEBP")
      end

      if photo.byte_size > 5.megabytes
        errors.add(:photos, "must be less than 5MB")
      end
    end
  end
end
