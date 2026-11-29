# Match entre les deux équipes, dans un restaurant ou dans tous (le grand match) : la note
# de chacune, et l'avantage. Les visites qui comptent sont celles de Visit.latest_counted.
class Match
  # Matchs des restaurants publiés, par identifiant de restaurant, en une requête.
  def self.for(restaurants)
    ids = restaurants.select(&:published?).map(&:id)
    scores = ids.index_with { {} }
    tally(ids, :restaurant_id) do |(restaurant_id), team, visit_scores|
      (scores[restaurant_id][team] ||= []).concat(visit_scores)
    end
    scores.transform_values { |by_team| new(by_team) }
  end

  # Le grand match, en une requête : la moyenne de toutes les visites qui comptent dans les
  # restaurants publiés, et non une moyenne des notes des restaurants. Une personne peut y
  # avoir plusieurs avis : le seuil porte sur les personnes.
  def self.global
    scores, people = {}, {}
    tally(Restaurant.published.select(:id), :user_id) do |(user_id), team, visit_scores|
      (scores[team] ||= []).concat(visit_scores)
      (people[team] ||= Set.new) << user_id
    end
    new(scores, people.transform_values(&:size))
  end

  # La base regroupe les visites aux réponses identiques : chaque groupe donne la valeur
  # des clés demandées, l'équipe et une note par visite.
  def self.tally(restaurant_ids, *keys)
    groups = Visit.from(Visit.latest_counted(restaurant_ids), :visits)
      .group(*keys, :team, :accompaniment, :accompaniment_rating, *Scoring::QUESTIONS).count
    groups.each do |group, count|
      team, accompaniment, accompaniment_rating, *answers = group.drop(keys.size)
      score = Scoring.score(team:, accompaniment:, accompaniment_rating:, answers:)
      yield group.take(keys.size), team, [ score ] * count
    end
  end
  private_class_method :tally

  # scores : notes des visites qui comptent, par équipe. people : personnes différentes, par
  # équipe ; dans un restaurant, une personne n'a qu'un avis qui compte.
  def initialize(scores, people = scores.transform_values(&:size))
    @scores = scores
    @people = people
  end

  # Note d'une équipe, non arrondie ; nil tant qu'il manque des personnes.
  def score(team)
    scores = @scores.fetch(team, [])
    Rational(scores.sum, scores.size) if missing(team).zero?
  end

  # Avis comptés pour une équipe.
  def count(team)
    @scores.fetch(team, []).size
  end

  # Personnes qui manquent à une équipe pour avoir sa note.
  def missing(team)
    [ Scoring::MIN_PEOPLE - @people.fetch(team, 0), 0 ].max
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
