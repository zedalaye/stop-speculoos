class Restaurant < ApplicationRecord
  include Moderatable

  belongs_to :user, optional: true # auteur ; inconnu pour les plus anciens
  has_many :visits, dependent: :destroy
  has_many :reactions, as: :reactable, dependent: :destroy

  validates :name, presence: true, length: { minimum: 2, maximum: 100 }
  validates :address, presence: true, length: { maximum: 255 }
  validates :latitude, presence: true, numericality: { in: -90..90 }
  validates :longitude, presence: true, numericality: { in: -180..180 }

  # On n'ajoute pas de visite à un restaurant refusé.
  scope :open_to_visits, -> { where(rejected_at: nil) }

  # Calculate the percentage of visits without speculoos
  def speculoos_free_percentage
    return 0 if visits.moderated.none?

    total = visits.moderated.count
    speculoos_free = visits.moderated.where(has_speculoos: false).count

    (speculoos_free.to_f / total * 100).round
  end

  # Décompte des visites validées, pour la fiche du restaurant.
  def visit_statistics
    counts = visits.moderated.group(:has_speculoos).count
    with_speculoos = counts.fetch(true, 0)
    without_speculoos = counts.fetch(false, 0)

    { total: with_speculoos + without_speculoos, with_speculoos:, without_speculoos: }
  end

  # Determine marker color for map (green = 100% speculoos-free, red = 100% with speculoos)
  def marker_color
    percentage = speculoos_free_percentage

    if percentage == 100
      "green"
    elsif percentage == 0
      "red"
    else
      "orange"
    end
  end
end
