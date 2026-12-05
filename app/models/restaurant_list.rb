# La page « Restaurants » : la liste paginée et la carte par zone, avec les mêmes filtres.
# Seulement les restaurants publiés, jamais celui d'un compte en attente, même le sien.
#
# Filtres : q (nom ou ville, comme la recherche d'une visite : Restaurant.matching), region,
# biscuit (ce qui accompagnait la boisson à la dernière visite : speculoos, other, nothing, ou
# none = pas encore de visite). Une valeur inconnue est ignorée. Une requête qui n'a aucun mot
# à chercher (une lettre seule) ne trouve rien.
#
# Requêtes constantes : une page de liste en coûte deux (restaurants, biscuits), trois avec
# le filtre du biscuit ; une zone de carte, deux ou trois. Le biscuit se cherche pour tous les
# restaurants que les autres filtres retiennent, en une requête : à des dizaines de milliers de
# restaurants, il faudrait le garder en base.
class RestaurantList
  PAGE_SIZE = 24
  MAX_PAGE = 200
  BISCUITS = %w[speculoos other nothing none].freeze

  # Au-delà de ce nombre de restaurants dans la zone, la carte reçoit des groupes (une grille
  # de GRID x GRID cases) plutôt que des marqueurs. Une zone plus étroite que MIN_SPAN
  # (en degrés, environ 150 m) montre ses marqueurs, au plus MARKER_LIMIT : les groupes n'y
  # sépareraient plus rien.
  MARKER_LIMIT = 100
  GRID = 6
  MIN_SPAN = 0.0015

  # La zone affichée par la carte, en degrés.
  Zone = Data.define(:south, :west, :north, :east) do
    # Les quatre bornes lues dans des textes (south, west, north, east), ou nil si l'une manque,
    # n'est pas un nombre, sort du globe ou si la zone est vide ou renversée.
    def self.parse(south:, west:, north:, east:)
      values = [ south, west, north, east ].map { |value| value.is_a?(String) && value.match?(/\A-?\d{1,3}(\.\d{1,10})?\z/) ? Float(value) : nil }
      return if values.any?(&:nil?)

      zone = new(*values)
      zone if zone.valid?
    end

    def valid?
      south.between?(-90, 90) && north.between?(-90, 90) && west.between?(-180, 180) && east.between?(-180, 180) && south < north && west < east
    end
  end

  attr_reader :query, :region, :biscuit, :page

  def initialize(query: nil, region: nil, biscuit: nil, page: 1)
    @query = query.to_s.squish.first(Restaurant::SEARCH_MAX_LENGTH)
    @region = region if Region::ALL.include?(region)
    @biscuit = biscuit if BISCUITS.include?(biscuit)
    @page = page.to_s.match?(/\A\d{1,4}\z/) ? page.to_i.clamp(1, MAX_PAGE) : 1
  end

  # Les filtres en vigueur, pour les adresses de la page et de la carte.
  def filters
    { q: query.presence, region:, biscuit: }.compact
  end

  def filtered?
    filters.any?
  end

  # Une requête dont rien ne se cherche : on le dit plutôt que d'afficher tous les restaurants.
  def unusable_query?
    query.present? && Restaurant.matching(query).nil?
  end

  # Les restaurants de la page.
  def restaurants
    load_page.first
  end

  def next_page?
    load_page.last
  end

  def previous_page?
    page > 1
  end

  # Dernière visite de chaque restaurant de la page qui en a une, par identifiant.
  def biscuits
    load_page # fixe déjà les biscuits quand on filtre par biscuit
    @biscuits ||= Visit.latest_biscuits(restaurants.map(&:id))
  end

  # Clés des régions qui ont un restaurant publié, quels que soient les filtres.
  def regions
    @regions ||= Restaurant.published.where.not(region: nil).distinct.pluck(:region)
  end

  # Coins sud-ouest et nord-est des restaurants retenus, pour cadrer la carte quand on filtre.
  def extent
    return unless filtered?

    south, west, north, east = selection.pick(Arel.sql("MIN(latitude)"), Arel.sql("MIN(longitude)"), Arel.sql("MAX(latitude)"), Arel.sql("MAX(longitude)"))
    [ [ south.to_f, west.to_f ], [ north.to_f, east.to_f ] ] if south
  end

  # Ce que la carte montre dans la zone : des restaurants (avec leur dernier biscuit), ou des
  # groupes s'il y en a trop. Un groupe a sa position moyenne, son nombre et la zone qu'il couvre.
  Shown = Struct.new(:restaurants, :biscuits, :clusters)

  def zone(zone)
    inside = selection.where(latitude: zone.south..zone.north, longitude: zone.west..zone.east)
    if zone.north - zone.south > MIN_SPAN && inside.limit(MARKER_LIMIT + 1).count > MARKER_LIMIT
      Shown.new([], {}, clusters(inside, zone))
    else
      found = inside.order(:id).limit(MARKER_LIMIT).to_a
      Shown.new(found, Visit.latest_biscuits(found.map(&:id)), [])
    end
  end

  private

  # Les restaurants publiés que les filtres retiennent, sans ordre.
  def selection
    @selection ||= begin
      found = Restaurant.published
      found = found.where(region:) if region
      found = Restaurant.matching(query, found) || found.none if query.present?
      found = with_biscuit(found) if biscuit
      found
    end
  end

  def with_biscuit(found)
    @all_biscuits = Visit.latest_biscuits(found.select(:id))
    ids = @all_biscuits.select { |_, visit| visit.accompaniment == biscuit }.keys
    biscuit == "none" ? found.where.not(id: @all_biscuits.keys) : found.where(id: ids)
  end

  def load_page
    @loaded ||= begin
      found = selection.best_first(query).offset((page - 1) * PAGE_SIZE).limit(PAGE_SIZE + 1).to_a
      @biscuits = @all_biscuits.slice(*found.first(PAGE_SIZE).map(&:id)) if @all_biscuits
      [ found.first(PAGE_SIZE), found.size > PAGE_SIZE ]
    end
  end

  # Une case de la grille par groupe : GRID x GRID cases au plus, une requête.
  def clusters(inside, zone)
    height, width = (zone.north - zone.south) / GRID, (zone.east - zone.west) / GRID
    row = Arel.sql("FLOOR((latitude - #{zone.south.to_f}) / #{height.to_f})")
    column = Arel.sql("FLOOR((longitude - #{zone.west.to_f}) / #{width.to_f})")
    inside.group(row, column).pluck(
      Arel.sql("COUNT(*)"), Arel.sql("AVG(latitude)"), Arel.sql("AVG(longitude)"),
      Arel.sql("MIN(latitude)"), Arel.sql("MIN(longitude)"), Arel.sql("MAX(latitude)"), Arel.sql("MAX(longitude)")
    ).map do |count, latitude, longitude, south, west, north, east|
      { count:, latitude: latitude.to_f, longitude: longitude.to_f, bounds: [ [ south.to_f, west.to_f ], [ north.to_f, east.to_f ] ] }
    end
  end
end
