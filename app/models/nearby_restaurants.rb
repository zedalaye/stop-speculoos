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
    lat_margin = RADIUS / METERS_PER_DEGREE * 1.01
    cos = Math.cos(latitude * Math::PI / 180).clamp(0.01, 1)
    lng_margin = [ lat_margin / cos, 180 ].min
    squared = [ "power(latitude - ?, 2) + power((longitude - ?) * ?, 2)", latitude, longitude, cos ]

    found = Restaurant.choosable_by(user)
      .where(latitude: (latitude - lat_margin)..(latitude + lat_margin), longitude: (longitude - lng_margin)..(longitude + lng_margin))
      .where("power(latitude - ?, 2) + power((longitude - ?) * ?, 2) <= ?", latitude, longitude, cos, (RADIUS / METERS_PER_DEGREE)**2)
      .order(Arel.sql(Restaurant.sanitize_sql_array(squared)), :id)
      .limit(LIMIT)

    here = Restaurant.new(latitude:, longitude:)
    found.map { |restaurant| Found.new(restaurant, restaurant.distance_to(here)) }
      .select { |result| result.distance <= RADIUS }
  end

  # Arrondie aux 10 mètres : la position n'est pas plus précise. 0 : moins de 10 m.
  def self.rounded(distance)
    (distance / 10.0).round * 10
  end
end
