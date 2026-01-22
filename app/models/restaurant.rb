class Restaurant < ApplicationRecord
  has_many :visits, dependent: :destroy
  has_many :reactions, as: :reactable, dependent: :destroy

  validates :name, presence: true, length: { minimum: 2, maximum: 100 }
  validates :address, presence: true
  validates :latitude, :longitude, presence: true, numericality: true

  scope :moderated, -> { where(moderated: true) }
  scope :pending_moderation, -> { where(moderated: false) }

  # Calculate the percentage of visits without speculoos
  def speculoos_free_percentage
    return 0 if visits.moderated.none?

    total = visits.moderated.count
    speculoos_free = visits.moderated.where(has_speculoos: false).count

    (speculoos_free.to_f / total * 100).round
  end

  # Determine marker color for map (green = 100% speculoos-free, red = 100% with speculoos)
  def marker_color
    percentage = speculoos_free_percentage

    if percentage == 100
      'green'
    elsif percentage == 0
      'red'
    else
      'orange'
    end
  end
end
