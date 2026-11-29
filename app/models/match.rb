# Match entre les deux équipes dans un restaurant : la note de chacune, et l'avantage.
class Match
  # Matchs des restaurants publiés, par identifiant de restaurant, en une requête. Pour
  # chaque personne, seule sa dernière visite compte, toutes équipes confondues.
  def self.for(restaurants)
    ids = restaurants.select(&:published?).map(&:id)
    latest = Visit.counted.where(restaurant_id: ids).select("DISTINCT ON (visits.restaurant_id, visits.user_id) visits.*")
      .order(:restaurant_id, :user_id, created_at: :desc, id: :desc)
    people = Visit.from(latest, :visits).group(:restaurant_id, :team, :accompaniment, :accompaniment_rating, *Scoring::QUESTIONS).count

    scores = ids.index_with { {} }
    people.each do |(restaurant_id, team, accompaniment, accompaniment_rating, *answers), count|
      score = Scoring.score(team:, accompaniment:, accompaniment_rating:, answers:)
      (scores[restaurant_id][team] ||= []).concat([ score ] * count)
    end
    scores.transform_values { |by_team| new(by_team) }
  end

  # scores : notes des visites qui comptent, par équipe.
  def initialize(scores)
    @scores = scores
  end

  # Note d'une équipe, non arrondie ; nil tant qu'il manque des avis.
  def score(team)
    scores = @scores.fetch(team, [])
    Rational(scores.sum, scores.size) if missing(team).zero?
  end

  # Avis qui manquent à une équipe pour avoir sa note.
  def missing(team)
    [ Scoring::MIN_PEOPLE - @scores.fetch(team, []).size, 0 ].max
  end

  def started?
    @scores.any?
  end

  # Équipe qui a l'avantage, "draw" si le match est nul, nil tant qu'une note manque.
  def advantage
    stop, love = score("stop"), score("love")
    return unless stop && love
    return "draw" if (stop - love).abs < Scoring::DRAW_GAP

    stop > love ? "stop" : "love"
  end
end
