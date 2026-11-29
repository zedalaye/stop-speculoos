# Textes d'un match, les mêmes sur la carte, la liste et la fiche.
module MatchesHelper
  def match_label(match)
    return t("match.not_started") unless match.started?

    case match.advantage
    when "draw" then t("match.draw")
    when nil then t("match.starting", missing: match_missing(match))
    else t("match.advantage", team: t("teams.names.#{match.advantage}"))
    end
  end

  # Notes déjà disponibles, arrondies pour l'affichage seulement.
  def match_scores(match)
    Scoring::TEAMS.filter_map do |team|
      score = match.score(team)
      t("match.score", team: t("teams.names.#{team}"), score: number_with_precision(score, precision: 1)) if score
    end
  end

  # Pour la carte (JSON) : rien d'autre que ce que la liste affiche.
  def match_summary(match)
    { advantage: match.advantage, label: match_label(match), scores: match_scores(match) } if match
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
