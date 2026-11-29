module PagesHelper
  # Chiffre des règles, lu dans le code : sans décimale inutile, au format de la langue.
  def rules_number(value)
    number_with_precision(value, precision: 1, strip_insignificant_zeros: true)
  end

  # Les noms des équipes, pour les textes qui les citent.
  def team_names
    Scoring::TEAMS.to_h { |team| [ team.to_sym, t("teams.names.#{team}") ] }
  end

  # Note d'une visite avec un speculoos et la meilleure réponse à chaque question.
  def rules_example_score(team)
    answers = Array.new(Scoring::QUESTIONS.size, Scoring::ANSWERS.size - 1)
    rules_number(Scoring.score(team:, accompaniment: "speculoos", accompaniment_rating: nil, answers:))
  end
end
