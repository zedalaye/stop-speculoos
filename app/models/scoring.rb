# Le barème des points et les questions de soin. Tout se règle ici : les scores sont
# recalculés depuis les visites à chaque affichage (Scoreboard), donc changer une valeur
# s'applique à tout l'historique, sans migration.
module Scoring
  TEAMS = %w[stop love].freeze

  # Le barème, en un seul endroit. Une visite acceptée rapporte à l'équipe de son auteur :
  # - visit : la visite elle-même, avec un compte ;
  # - biscuit : selon ce qui accompagnait la boisson, par équipe (peut être négatif) ;
  # - answers : au moins answers_min réponses aux questions de soin (sans « Je préfère ne
  #   pas me prononcer ») ;
  # - comment : un avis écrit d'au moins comment_min_length caractères ;
  # - welcome : une fois par compte, à sa première visite acceptée ;
  # - guest_visit : une visite sans compte, rien d'autre (ni biscuit, ni bonus).
  POINTS = {
    visit: 1,
    biscuit: {
      "love" => { "speculoos" => 4, "nothing" => 0, "other" => 0 },
      "stop" => { "speculoos" => -1, "nothing" => 3, "other" => 6 }
    },
    answers: 1,
    answers_min: 3,
    comment: 1,
    comment_min_length: 30,
    welcome: 10,
    guest_visit: 1
  }.freeze

  # Questions de soin, facultatives : « Ton avis sur le resto ». Une réponse vaut son rang
  # (0 à 2), nil pour « Je préfère ne pas me prononcer ».
  QUESTIONS = %i[enthusiasm atmosphere welcome attentiveness ending].freeze
  ANSWERS = %i[worse as_expected better].freeze

  # Échelle des réponses (visits.answer_scale) : 1 pour l'ancienne (« Pas vraiment » à
  # « Énormément », 0 à 3), gardée telle quelle et hors de l'avis moyen.
  ANSWER_SCALE = 2

  # Points d'une visite acceptée, sans la bienvenue. answered : nombre de réponses aux
  # questions de soin ; comment_length : longueur de l'avis écrit, en caractères.
  def self.visit_points(team:, accompaniment:, guest: false, answered: 0, comment_length: 0)
    return POINTS[:guest_visit] if guest

    POINTS[:visit] + POINTS[:biscuit].fetch(team).fetch(accompaniment) +
      (answered >= POINTS[:answers_min] ? POINTS[:answers] : 0) +
      (comment_length >= POINTS[:comment_min_length] ? POINTS[:comment] : 0)
  end

  # Le plus qu'une visite avec un compte peut rapporter, sans la bienvenue.
  def self.max_visit_points
    TEAMS.map { |team| visit_points(team:, accompaniment: best_biscuit(team), answered: QUESTIONS.size, comment_length: POINTS[:comment_min_length]) }.max
  end

  # Ce qui rapporte le plus à une équipe.
  def self.best_biscuit(team)
    POINTS[:biscuit].fetch(team).max_by { |_, points| points }.first
  end
end
