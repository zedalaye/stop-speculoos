# Questions, barème et seuils des notes. Tout se règle ici. Les calculs sont exacts
# (entiers et fractions) : les seuils ne dépendent d'aucun arrondi.
module Scoring
  TEAMS = %w[stop love].freeze

  # Questions sur le soin, et réponses possibles : une réponse vaut son rang (0 à 3).
  QUESTIONS = %i[enthusiasm atmosphere welcome attentiveness ending].freeze
  ANSWERS = %i[not_really a_little a_lot hugely].freeze
  MIN_ANSWERS = 3 # sans compter « Je ne sais pas »

  SCALE = 10 # les notes sont sur 10

  # Note du biscuit sur SCALE. Autre chose : selon la réponse à « C'était bon et soigné ? ».
  BISCUIT = {
    "love" => { "speculoos" => 10, "nothing" => 0, "other" => [ 1, 3, 5, 7 ] },
    "stop" => { "speculoos" => 0, "nothing" => 5, "other" => [ 4, 6, 8, 10 ] }
  }.freeze
  BISCUIT_WEIGHT = 6/10r # le reste pour le soin

  MIN_PEOPLE = 3 # personnes différentes par équipe, pour afficher sa note
  DRAW_GAP = 5/10r # écart en dessous duquel le match est nul

  # Note d'une visite sur 10, pour son équipe. answers : réponses aux questions, nil pour
  # « Je ne sais pas ».
  def self.score(team:, accompaniment:, accompaniment_rating:, answers:)
    biscuit = BISCUIT.fetch(team).fetch(accompaniment)
    biscuit = biscuit.fetch(accompaniment_rating) if biscuit.is_a?(Array)

    BISCUIT_WEIGHT * biscuit + (1 - BISCUIT_WEIGHT) * care(answers.compact)
  end

  def self.care(answers)
    Rational(answers.sum * SCALE, answers.size * (ANSWERS.size - 1))
  end
  private_class_method :care
end
