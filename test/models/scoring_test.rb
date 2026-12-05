require "test_helper"

class ScoringTest < ActiveSupport::TestCase
  test "barème : les 6 cas biscuit × équipe, sans bonus" do
    expected = {
      [ "love", "speculoos" ] => 5, [ "love", "nothing" ] => 1, [ "love", "other" ] => 1,
      [ "stop", "speculoos" ] => 0, [ "stop", "nothing" ] => 4, [ "stop", "other" ] => 7
    }
    expected.each do |(team, accompaniment), points|
      assert_equal points, Scoring.visit_points(team:, accompaniment:), "#{team} #{accompaniment}"
    end
    assert_equal expected.keys.sort, Scoring::TEAMS.product(Visit.accompaniments.keys).sort
  end

  test "bonus des réponses : à partir de 3 sur 5, une seule fois" do
    assert_equal [ 4, 4, 4, 5, 5, 5 ], (0..5).map { |answered| Scoring.visit_points(team: "stop", accompaniment: "nothing", answered:) }
  end

  test "bonus de l'avis écrit : à partir de 30 caractères" do
    assert_equal [ 5, 5, 6, 6 ], [ 0, 29, 30, 1000 ].map { |comment_length| Scoring.visit_points(team: "love", accompaniment: "speculoos", comment_length:) }
  end

  test "les deux bonus ensemble : jusqu'à 9 points par visite" do
    assert_equal 9, Scoring.visit_points(team: "stop", accompaniment: "other", answered: 3, comment_length: 30)
    assert_equal 7, Scoring.visit_points(team: "love", accompaniment: "speculoos", answered: 5, comment_length: 200)
    assert_equal 9, Scoring.max_visit_points
    assert_equal({ "stop" => "other", "love" => "speculoos" }, Scoring::TEAMS.index_with { |team| Scoring.best_biscuit(team) })
  end

  test "sans compte : 1 point, quels que soient le biscuit, les réponses et l'avis" do
    Scoring::TEAMS.product(Visit.accompaniments.keys).each do |team, accompaniment|
      assert_equal 1, Scoring.visit_points(team:, accompaniment:, guest: true, answered: 5, comment_length: 300)
    end
  end

  test "le barème est dans une seule constante, figée" do
    assert Scoring::POINTS.frozen?
    assert_equal 10, Scoring::POINTS[:welcome]
    assert_equal(-1, Scoring::POINTS[:biscuit]["stop"]["speculoos"])
  end

  test "échelle des réponses : par rapport à ce qu'on attendait, trois réponses" do
    assert_equal %i[worse as_expected better], Scoring::ANSWERS
    assert_equal({ "fr" => [ "Moins bien que ce que j'attendais", "Comme je m'y attendais", "Mieux que ce que j'attendais", "Je préfère ne pas me prononcer" ],
                   "en" => [ "Worse than I expected", "As I expected", "Better than I expected", "I'd rather not say" ] },
      %w[fr en].index_with { |locale| I18n.with_locale(locale) { Scoring::ANSWERS.map { |answer| I18n.t("visits.answers.#{answer}") } + [ I18n.t("visits.no_opinion") ] } })
  end

  test "chaque question, réponse et équipe a ses textes, dans les deux langues" do
    keys = Scoring::QUESTIONS.flat_map { |question| [ "visits.questions.#{question}.title", "visits.questions.#{question}.statement", "activerecord.attributes.visit.#{question}" ] }
    keys += Scoring::ANSWERS.map { |answer| "visits.answers.#{answer}" }
    keys += VisitsHelper::OLD_ANSWERS.map { |answer| "visits.old_answers.#{answer}" }
    keys += Scoring::TEAMS.flat_map { |team| [ "teams.names.#{team}", "teams.slogans.#{team}", "teams.pitches.#{team}" ] }
    keys += Visit.accompaniments.keys.flat_map { |accompaniment| [ "visits.accompaniments.#{accompaniment}", "visits.served.#{accompaniment}", "biscuits.seen.#{accompaniment}" ] }
    I18n.available_locales.each { |locale| keys.each { |key| assert I18n.exists?(key, locale), "#{locale} #{key}" } }
  end
end
