require "test_helper"

class ScoringTest < ActiveSupport::TestCase
  test "barème de l'accompagnement, avec un soin de 10/10" do
    { [ "speculoos", nil ] => [ 4, 10 ], [ "nothing", nil ] => [ 7, 4 ],
      [ "other", 0 ] => [ 6.4, 4.6 ], [ "other", 1 ] => [ 7.6, 5.8 ], [ "other", 2 ] => [ 8.8, 7 ], [ "other", 3 ] => [ 10, 8.2 ] }.each do |(accompaniment, rating), (stop, love)|
      assert_equal stop.to_r.rationalize(1/100r), score("stop", accompaniment, rating), "Stop #{accompaniment} #{rating}"
      assert_equal love.to_r.rationalize(1/100r), score("love", accompaniment, rating), "Love #{accompaniment} #{rating}"
    end
  end

  test "le soin compte pour 40 %" do
    assert_equal 0, score("love", "nothing", nil, [ 0, 0, 0 ])
    assert_equal 4/3r, score("love", "nothing", nil, [ 1, 1, 1 ])
    assert_equal 2, score("love", "nothing", nil, [ 0, 3, 0, 3 ])
  end

  test "« Je ne sais pas » ne change pas la moyenne" do
    assert_equal score("stop", "nothing", nil, [ 1, 2, 3 ]), score("stop", "nothing", nil, [ 1, nil, 2, 3, nil ])
  end

  test "chaque question, réponse et équipe a ses textes, dans les deux langues" do
    keys = Scoring::QUESTIONS.flat_map { |question| [ "visits.questions.#{question}.title", "visits.questions.#{question}.statement", "activerecord.attributes.visit.#{question}" ] }
    keys += Scoring::ANSWERS.map { |answer| "visits.answers.#{answer}" }
    keys += Scoring::TEAMS.flat_map { |team| [ "teams.names.#{team}", "teams.slogans.#{team}", "teams.pitches.#{team}" ] }
    keys += Visit.accompaniments.keys.flat_map { |accompaniment| [ "visits.accompaniments.#{accompaniment}", "visits.served.#{accompaniment}" ] }
    I18n.available_locales.each { |locale| keys.each { |key| assert I18n.exists?(key, locale), "#{locale} #{key}" } }
  end

  private

  def score(team, accompaniment, accompaniment_rating, answers = [ 3, 3, 3, 3, 3 ])
    Scoring.score(team:, accompaniment:, accompaniment_rating:, answers:)
  end
end
