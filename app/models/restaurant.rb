class Restaurant < ApplicationRecord
  include Moderatable
  include Reactable

  belongs_to :user, optional: true # auteur ; inconnu pour les plus anciens
  has_many :visits, dependent: :destroy

  validates :name, presence: true, length: { minimum: 2, maximum: 100 }
  validates :address, presence: true, length: { maximum: 255 }
  validates :latitude, presence: true, numericality: { in: -90..90 }
  validates :longitude, presence: true, numericality: { in: -180..180 }

  # Identifiant du lieu chez Google, quand le restaurant vient de ses suggestions. Unique
  # (index partiel) : un lieu déjà dans l'app ne s'ajoute pas une seconde fois. Un restaurant
  # refusé le libère : le même lieu peut être proposé à nouveau.
  normalizes :google_place_id, with: ->(id) { id.strip.presence }
  validates :google_place_id, format: { with: /\A[A-Za-z0-9_-]+\z/ }, length: { maximum: 255 }, allow_nil: true
  before_save -> { self.google_place_id = nil }, if: :rejected?

  # Déduite de l'adresse à chaque enregistrement, jamais saisie. Vide : pas de code postal
  # français. Affichée aux seuls admins pour l'instant.
  validates :region, inclusion: { in: Region::ALL }, allow_nil: true
  before_save -> { self.region = Region.from_address(address) }

  # On n'ajoute pas de visite à un restaurant refusé.
  scope :open_to_visits, -> { where(rejected_at: nil) }

  # Ceux auxquels un compte peut ajouter une visite en les cherchant : publiés, ou en attente
  # et ajoutés par lui. Jamais un restaurant refusé ni celui d'un autre en attente, admin ou non.
  scope :choosable_by, ->(user) { user ? moderated.or(pending_moderation.where(user: user)) : moderated }

  SEARCH_PAGE_SIZE = 10
  SEARCH_MAX_PAGES = 20
  SEARCH_MAX_WORDS = RestaurantQuery::MAX_WORDS
  SEARCH_MAX_LENGTH = RestaurantQuery::MAX_LENGTH

  # Cherche dans le nom et l'adresse (donc la ville), sans accents ni casse : d'abord les
  # restaurants où tous les mots sont présents, puis ceux dont le nom compacté est égal ou
  # contient le texte compacté, puis les proches par trigrammes (RestaurantQuery). Une page de
  # résultats, et s'il y en a une suivante, en une requête bornée.
  def self.search(query, user:, page: 1)
    found = matching(query, choosable_by(user))
    return [ [], false ] unless found

    page = page.to_i.clamp(1, SEARCH_MAX_PAGES)
    results = found.best_first(query)
      .offset((page - 1) * SEARCH_PAGE_SIZE).limit(SEARCH_PAGE_SIZE + 1).to_a
    [ results.first(SEARCH_PAGE_SIZE), results.size > SEARCH_PAGE_SIZE ]
  end

  # Par nom, sans casse.
  scope :alphabetical, -> { order(Arel::Nodes::NamedFunction.new("lower", [ arel_table[:name] ]), :id) }

  # Les restaurants de la portée que la requête trouve, ou nil s'il n'y a aucun mot à chercher.
  # Mêmes règles et mêmes limites que search ; sans ordre (voir best_first).
  def self.matching(query, scope = all)
    parsed = RestaurantQuery.parse(query)
    scope.where(Arel.sql(parsed.condition)) if parsed
  end

  # Les plus pertinents d'abord (rang de RestaurantQuery), puis par nom.
  def self.best_first(query)
    parsed = RestaurantQuery.parse(query)
    return alphabetical unless parsed

    order(Arel.sql(parsed.rank), *parsed.closeness&.then { |sql| Arel.sql(sql) }).alphabetical
  end

  # Vrai si la base a pg_trgm (la migration le laisse facultatif). Lu une fois par processus ;
  # le dit une fois dans les journaux quand il manque.
  def self.trigram?
    return @trigram unless @trigram.nil?

    @trigram = connection.select_value("SELECT 1 FROM pg_extension WHERE extname = 'pg_trgm'").present?
    logger.warn("[recherche] pg_trgm absent : la recherche de restaurants ne tolère pas les fautes de frappe (colonne compact_name seule)") unless @trigram
    @trigram
  end

  # Ville, pour les vignettes de la galerie ; nil hors de France.
  def city
    Region.city(address)
  end

  # Comme choosable_by, plus un restaurant en attente d'un autre compte quand le compte connaît
  # son lieu Google (google_place_id, le même lieu choisi dans les suggestions) : il peut y
  # rattacher sa visite, sans que le restaurant soit public, trouvable par la recherche ni
  # dans les listes, ni que son auteur soit dit. Jamais sans compte, ni un restaurant refusé.
  def choosable_by?(user, google_place_id: nil)
    return true if published?
    return false unless status == :pending && user

    (user_id.present? && user_id == user.id) || (google_place_id.present? && google_place_id == self.google_place_id)
  end

  # Le nom et l'adresse peuvent être montrés à ce compte (nil : sans compte) : publiés, les
  # siens, ou pour un admin. Mêmes règles que visible_to.
  def readable_by?(user)
    published? || (user.present? && (user.admin? || user_id == user.id))
  end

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

  # À moins de DUPLICATE_DISTANCE de l'autre ; faux sans position.
  def near?(other)
    [ latitude, longitude, other.latitude, other.longitude ].none?(&:nil?) && distance_to(other) < DUPLICATE_DISTANCE
  end

  # Le lieu sur Google Maps, pour les admins ; aucun appel à Google côté serveur.
  def google_maps_url
    "https://www.google.com/maps/place/?q=place_id:#{ERB::Util.url_encode(google_place_id)}" if google_place_id
  end

  # En mètres, à vol d'oiseau (formule de haversine).
  def distance_to(other)
    radians = ->(degrees) { degrees.to_f * Math::PI / 180 }
    lat, other_lat = radians.(latitude), radians.(other.latitude)
    chord = Math.sin((other_lat - lat) / 2)**2 + Math.cos(lat) * Math.cos(other_lat) * Math.sin(radians.(other.longitude - longitude) / 2)**2
    2 * EARTH_RADIUS * Math.asin(Math.sqrt(chord.clamp(0, 1)))
  end
end
