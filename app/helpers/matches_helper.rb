# Textes d'un match, les mêmes sur la carte, la liste et la fiche. Les notes d'un restaurant
# ne se montrent que sur la fiche.
module MatchesHelper
  def match_label(match)
    return t("match.not_started") unless match.started?

    case match.advantage
    when "draw" then t("match.draw")
    when nil then t("match.starting", missing: match_missing(match))
    else t("match.advantage", team: t("teams.names.#{match.advantage}"))
    end
  end

  # Tendance du grand match. Les personnes qui manquent sont écrites dans l'équipe concernée.
  def grand_match_label(match)
    case match.advantage
    when "draw" then t("grand_match.draw")
    when nil then t("grand_match.starting")
    else t("grand_match.leading", team: t("teams.names.#{match.advantage}"))
    end
  end

  # Pour l'icône et la couleur : équipe en tête, "draw", ou "pending" tant qu'une note manque.
  def match_state(match)
    match.advantage || "pending"
  end

  # Glissement de la corde sur la fiche, en unités de la scène : vers l'équipe en tête (Stop
  # à gauche), proportionnel à l'écart et plafonné. Au milieu sinon, match nul compris.
  PULL_PER_POINT = 28
  MAX_PULL = 70

  def rope_pull(match)
    return 0 unless Scoring::TEAMS.include?(match.advantage)

    ((match.score("love") - match.score("stop")) * PULL_PER_POINT).round.clamp(-MAX_PULL, MAX_PULL)
  end

  # Arrondie pour l'affichage seulement.
  def match_score_value(score)
    number_with_precision(score, precision: 1)
  end

  # Pour la carte (JSON) : rien d'autre que ce que la liste affiche.
  def match_summary(match)
    { advantage: match.advantage, label: match_label(match) } if match
  end

  private

  def match_missing(match)
    missing = Scoring::TEAMS.filter_map do |team|
      count = match.missing(team)
      t("match.missing", count: count, team: t("teams.names.#{team}")) if count.positive?
    end
    missing.join(t("match.and"))
  end
end
