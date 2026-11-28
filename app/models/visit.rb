class Visit < ApplicationRecord
  belongs_to :user
  belongs_to :restaurant
  has_many :reactions, as: :reactable, dependent: :destroy

  has_many_attached :photos do |attachable|
    attachable.variant :thumb, resize_to_limit: [ 200, 200 ]
    attachable.variant :medium, resize_to_limit: [ 800, 600 ]
  end

  validates :has_speculoos, inclusion: { in: [ true, false ] }
  validates :comment, length: { maximum: 1000 }, allow_blank: true

  # Custom validation for photos (ActiveStorage validators need to be custom in Rails 8)
  validate :acceptable_photos

  scope :moderated, -> { where(moderated: true) }
  scope :pending_moderation, -> { where(moderated: false) }
  scope :recent, -> { order(created_at: :desc) }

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
