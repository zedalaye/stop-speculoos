# Les restaurants de l'app autour d'une position reçue du navigateur (« Je suis au restaurant »,
# ou position lue dans une photo) : à moins de RADIUS, les plus proches d'abord, LIMIT au plus.
# La position ne sert que le temps de la requête : jamais enregistrée ni journalisée.
class NearbyRestaurants
  RADIUS = 250 # mètres
  LIMIT = 10
  # Au-delà, la position (rayon de confiance donné par le navigateur) ne désigne plus un restaurant.
  MAX_ACCURACY = 500 # mètres
  # Arrondie à 4 décimales (environ 11 m en latitude) avant tout usage.
  DECIMALS = 4
  METERS_PER_DEGREE = Restaurant::EARTH_RADIUS * Math::PI / 180

  COORDINATE = /\A-?\d{1,3}(\.\d{1,10})?\z/
  ACCURACY = /\A\d{1,7}(\.\d{1,10})?\z/

  Found = Data.define(:restaurant, :distance)

  attr_reader :latitude, :longitude

  # La position lue dans des textes, ou nil si elle manque, n'est pas un nombre décimal ou sort du
  # globe. La précision est facultative (une photo n'en a pas toujours) ; si elle est là, c'est un
  # nombre positif.
  def self.parse(latitude:, longitude:, accuracy: nil)
    return unless [ latitude, longitude ].all? { |value| value.is_a?(String) && value.match?(COORDINATE) }
    return unless accuracy.nil? || accuracy == "" || (accuracy.is_a?(String) && accuracy.match?(ACCURACY))

    nearby = new(Float(latitude), Float(longitude), accuracy.present? ? Float(accuracy) : nil)
    nearby if nearby.valid?
  end

  def initialize(latitude, longitude, accuracy = nil)
    @latitude = latitude.round(DECIMALS)
    @longitude = longitude.round(DECIMALS)
    @accuracy = accuracy
  end

  def valid?
    latitude.between?(-90, 90) && longitude.between?(-180, 180)
  end

  # Le navigateur ne sait pas où l'on est à MAX_ACCURACY près (souvent un ordinateur, situé par
  # son adresse IP) : la liste ne voudrait rien dire.
  def imprecise?
    @accuracy.present? && @accuracy > MAX_ACCURACY
  end

  # Ceux que le compte peut choisir, comme la recherche par nom (Restaurant.choosable_by), en une
  # requête bornée : la zone autour de la position (index latitude, longitude), puis la distance
  # approchée (plan local, exacte au mètre près à cette échelle), triée et limitée par la base.
  def for(user)
    around(Restaurant.choosable_by(user))
  end

  # Ceux de la portée, à moins de radius, limit au plus (pour les admins : MoveTargets).
  def around(scope, radius: RADIUS, limit: LIMIT)
    lat_margin = radius / METERS_PER_DEGREE * 1.01
    cos = Math.cos(latitude * Math::PI / 180).clamp(0.01, 1)
    lng_margin = [ lat_margin / cos, 180 ].min

    found = scope
      .where(latitude: (latitude - lat_margin)..(latitude + lat_margin), longitude: (longitude - lng_margin)..(longitude + lng_margin))
      .where(squared_distance(cos).lteq(bind("radius", (radius / METERS_PER_DEGREE)**2)))
      .order(squared_distance(cos).asc, :id)
      .limit(limit)

    here = Restaurant.new(latitude:, longitude:)
    found.map { |restaurant| Found.new(restaurant, restaurant.distance_to(here)) }
      .select { |result| result.distance <= radius }
  end

  # (latitude - lat)² + ((longitude - lng) × cos)², en degrés de latitude au carré. La position
  # n'entre dans la requête que par des paramètres liés, jamais dans le texte SQL.
  def squared_distance(cos)
    table = Restaurant.arel_table
    square = ->(node) { Arel::Nodes::NamedFunction.new("power", [ Arel::Nodes::Grouping.new(node), Arel::Nodes.build_quoted(2) ]) }
    north = Arel::Nodes::Subtraction.new(table[:latitude], bind("latitude", latitude))
    east = Arel::Nodes::Multiplication.new(Arel::Nodes::Grouping.new(Arel::Nodes::Subtraction.new(table[:longitude], bind("longitude", longitude))), bind("cos", cos))
    Arel::Nodes::Grouping.new(Arel::Nodes::Addition.new(square.(north), square.(east)))
  end

  def bind(name, value)
    Arel::Nodes::BindParam.new(ActiveRecord::Relation::QueryAttribute.new(name, value, ActiveRecord::Type::Float.new))
  end

  # Arrondie aux 10 mètres : la position n'est pas plus précise. 0 : moins de 10 m.
  def self.rounded(distance)
    (distance / 10.0).round * 10
  end
end
