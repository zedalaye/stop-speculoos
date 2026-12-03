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
  SEARCH_MAX_WORDS = 6
  SEARCH_MAX_LENGTH = 100

  # Lettres accentuées de l'alphabet latin, en majuscules aussi : lower() ne les change pas
  # avec une base en locale C. Apostrophes et tirets séparent les mots.
  ACCENTED = "àáâãäåāçćčèéêëēėęìíîïīñńòóôõöøōśšùúûüūýÿžźżÀÁÂÃÄÅĀÇĆČÈÉÊËĒĖĘÌÍÎÏĪÑŃÒÓÔÕÖØŌŚŠÙÚÛÜŪÝŸŽŹŻ'’-".freeze
  UNACCENTED = "aaaaaaaccceeeeeeeiiiiinnooooooossuuuuuyyzzzaaaaaaaccceeeeeeeiiiiinnooooooossuuuuuyyzzz   ".freeze

  # Cherche dans le nom et l'adresse (donc la ville), sans accents ni casse : chaque mot doit y
  # être. Une page de résultats, et s'il y en a une suivante. Une requête, sans extension de
  # PostgreSQL : le texte est comparé tel quel, ce qui suffit pour quelques milliers de lignes.
  # Seuls les lettres et les chiffres sont cherchés : ni % ni _ n'arrivent dans LIKE.
  def self.search(query, user:, page: 1)
    found = matching(query, choosable_by(user))
    return [ [], false ] unless found

    page = page.to_i.clamp(1, SEARCH_MAX_PAGES)
    results = found.alphabetical
      .offset((page - 1) * SEARCH_PAGE_SIZE).limit(SEARCH_PAGE_SIZE + 1).to_a
    [ results.first(SEARCH_PAGE_SIZE), results.size > SEARCH_PAGE_SIZE ]
  end

  # Par nom, sans casse.
  scope :alphabetical, -> { order(Arel::Nodes::NamedFunction.new("lower", [ arel_table[:name] ]), :id) }

  # Les restaurants de la portée dont le nom ou l'adresse contient tous les mots de la requête
  # (mêmes règles et mêmes limites que search), ou nil s'il n'y a aucun mot à chercher.
  def self.matching(query, scope = all)
    words = query.to_s.first(SEARCH_MAX_LENGTH).split(/[^\p{L}\p{N}]+/).select { |word| word.length >= 2 }.first(SEARCH_MAX_WORDS)
    return if words.empty?

    text = searchable(Arel::Nodes::InfixOperation.new("||", Arel::Nodes::InfixOperation.new("||", arel_table[:name], quoted(" ")), arel_table[:address]))
    words.reduce(scope) do |found, word|
      pattern = Arel::Nodes::NamedFunction.new("concat", [ quoted("%"), searchable(quoted(word)), quoted("%") ])
      found.where(Arel::Nodes::Matches.new(text, pattern, nil, true))
    end
  end

  # Le texte (nœud Arel) sans accents ni casse.
  def self.searchable(node)
    ligatures = { "œ" => "oe", "Œ" => "oe", "æ" => "ae", "Æ" => "ae" }.reduce(node) do |text, (from, to)|
      Arel::Nodes::NamedFunction.new("replace", [ text, quoted(from), quoted(to) ])
    end
    Arel::Nodes::NamedFunction.new("lower", [ Arel::Nodes::NamedFunction.new("translate", [ ligatures, quoted(ACCENTED), quoted(UNACCENTED) ]) ])
  end

  def self.quoted(text)
    Arel::Nodes.build_quoted(text)
  end
  private_class_method :searchable, :quoted

  # Ville, pour les vignettes de la galerie ; nil hors de France.
  def city
    Region.city(address)
  end

  def choosable_by?(user)
    published? || (status == :pending && user_id.present? && user_id == user&.id)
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
