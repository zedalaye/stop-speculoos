# Textes du grand match (Scoreboard) et du dernier biscuit vu dans un restaurant, les mêmes
# sur la carte, la liste et la fiche.
module MatchesHelper
  # Tendance du grand match : l'équipe en tête et son avance, ou l'égalité.
  def grand_match_label(board)
    return t("grand_match.starting") unless board.started?
    return t("grand_match.draw") if board.leader == "draw"

    t("grand_match.leading", team: t("teams.names.#{board.leader}"), count: board.gap)
  end

  # Pour l'icône et la couleur : équipe en tête, "draw" à égalité, "pending" avant le premier point.
  def match_state(board)
    board.started? ? board.leader : "pending"
  end

  # Glissement de la corde, en unités de la scène : vers l'équipe en tête (Stop à gauche),
  # selon la part de l'écart dans tous les points, et plafonné. Au milieu à égalité.
  MAX_PULL = 70

  def rope_pull(board)
    weight = Scoring::TEAMS.sum { |team| board.total(team).abs }
    return 0 if weight.zero?

    (Rational(board.total("love") - board.total("stop"), weight) * MAX_PULL).round.clamp(-MAX_PULL, MAX_PULL)
  end

  # Points écrits avec leur signe quand il le faut : « −1 », « 0 », « 12 ».
  def points_value(points)
    points.negative? ? "−#{points.abs}" : points.to_s
  end

  # Dernier biscuit vu (une visite de Visit.latest_biscuits), ou nil : pour l'icône et la couleur.
  def biscuit_state(visit)
    visit ? visit.accompaniment : "pending"
  end

  def biscuit_label(visit)
    visit ? t("biscuits.seen.#{visit.accompaniment}") : t("biscuits.none")
  end

  # Pour la carte (JSON) : rien d'autre que ce que la liste affiche.
  def biscuit_summary(visit)
    { state: biscuit_state(visit), label: biscuit_label(visit) }
  end
end
