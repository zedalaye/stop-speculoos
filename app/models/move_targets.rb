# Pour les admins : restaurants vers lesquels déplacer les visites d'un restaurant (VisitMove),
# jamais lui-même ni un refusé. Proposés d'abord : ses doublons possibles, puis les plus proches
# (moins de RADIUS). Ensuite, ceux que la recherche par nom trouve (mêmes règles que celle du
# formulaire de visite).
class MoveTargets
  RADIUS = 1_000 # mètres
  SUGGESTED = 10
  FOUND = 20

  Target = Data.define(:restaurant, :distance, :duplicate)

  attr_reader :query

  def initialize(from, query: "")
    @from = from
    @query = query.to_s.squish.first(Restaurant::SEARCH_MAX_LENGTH)
  end

  def suggested
    @suggested ||= begin
      duplicates = Restaurant.possible_duplicates([ @from ]).fetch(@from.id).reject(&:rejected?)
      (duplicates + nearby).uniq.first(SUGGESTED).map { |restaurant| target(restaurant, duplicates.include?(restaurant)) }
    end
  end

  # Résultats de la recherche, sans ceux déjà proposés ; vide sans texte.
  def found
    found = Restaurant.matching(@query, candidates.where.not(id: suggested.map { |target| target.restaurant.id }))
    return [] unless found

    found.best_first(@query).limit(FOUND).map { |restaurant| target(restaurant, false) }
  end

  private

  def candidates
    Restaurant.open_to_visits.where.not(id: @from.id)
  end

  def nearby
    return [] if @from.latitude.nil? || @from.longitude.nil?

    NearbyRestaurants.new(@from.latitude.to_f, @from.longitude.to_f).around(candidates, radius: RADIUS, limit: SUGGESTED).map(&:restaurant)
  end

  def target(restaurant, duplicate)
    Target.new(restaurant, @from.distance_to(restaurant), duplicate)
  end
end
