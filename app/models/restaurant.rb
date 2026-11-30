class Restaurant < ApplicationRecord
  include Moderatable
  include Reactable

  belongs_to :user, optional: true # auteur ; inconnu pour les plus anciens
  has_many :visits, dependent: :destroy

  validates :name, presence: true, length: { minimum: 2, maximum: 100 }
  validates :address, presence: true, length: { maximum: 255 }
  validates :latitude, presence: true, numericality: { in: -90..90 }
  validates :longitude, presence: true, numericality: { in: -180..180 }

  # On n'ajoute pas de visite à un restaurant refusé.
  scope :open_to_visits, -> { where(rejected_at: nil) }

  # Deux restaurants au même nom, à moins de cette distance, sont peut-être un doublon.
  DUPLICATE_DISTANCE = 150 # mètres
  EARTH_RADIUS = 6_371_000 # mètres

  # Pour les admins seulement : les autres restaurants, quel que soit leur état, au nom proche
  # et à moins de DUPLICATE_DISTANCE. Identifiant de restaurant => ces restaurants. Une requête,
  # qui ne retient que les latitudes voisines ; le reste est comparé ici.
  def self.possible_duplicates(restaurants)
    margin = DUPLICATE_DISTANCE / (EARTH_RADIUS * Math::PI / 180) * 1.01
    nearby = restaurants.map { |restaurant| where(latitude: (restaurant.latitude - margin)..(restaurant.latitude + margin)) }
    by_name = nearby.reduce(none, :or).order(:id).group_by(&:comparable_name)

    restaurants.to_h do |restaurant|
      namesakes = restaurant.comparable_name.empty? ? [] : by_name.fetch(restaurant.comparable_name, [])
      [ restaurant.id, namesakes.select { |other| other != restaurant && restaurant.distance_to(other) < DUPLICATE_DISTANCE } ]
    end
  end

  # Nom sans accents, casse, ponctuation ni espaces.
  def comparable_name
    name.unicode_normalize(:nfkd).downcase.gsub(/[#{Username::LETTERS.keys.join}]/o, Username::LETTERS).gsub(/[^\p{L}\p{N}]/, "")
  end

  # En mètres, à vol d'oiseau (formule de haversine).
  def distance_to(other)
    radians = ->(degrees) { degrees.to_f * Math::PI / 180 }
    lat, other_lat = radians.(latitude), radians.(other.latitude)
    chord = Math.sin((other_lat - lat) / 2)**2 + Math.cos(lat) * Math.cos(other_lat) * Math.sin(radians.(other.longitude - longitude) / 2)**2
    2 * EARTH_RADIUS * Math.asin(Math.sqrt(chord.clamp(0, 1)))
  end

  # Enregistre un restaurant proposé par un compte.
  def submit
    user.with_lock do
      refusal = submission_refusal
      refusal ? refuse_submission(refusal) : save
    end
  end
end
