require "test_helper"

class MatchesHelperTest < ActionView::TestCase
  test "la corde glisse vers l'équipe en tête, en proportion de l'écart, jusqu'à un plafond" do
    # Stop à gauche (négatif), Love à droite.
    assert_equal(-14, pull(stop: 15/2r, love: 7))
    assert_equal(-28, pull(stop: 8, love: 7))
    assert_equal 42, pull(stop: 7, love: 17/2r)
    assert_equal 70, pull(stop: 4, love: 13/2r)
    assert_equal 70, pull(stop: 0, love: 10)
    assert_equal(-70, pull(stop: 10, love: 0))
  end

  test "corde au milieu : match nul, note manquante ou aucune visite" do
    assert_equal 0, pull(stop: 74/10r, love: 7)
    assert_equal 0, rope_pull(Match.new("stop" => [ 9, 9, 9 ], "love" => [ 1 ]))
    assert_equal 0, rope_pull(Match.new({}))
  end

  test "l'état d'un match : équipe en tête, nul, ou en attente" do
    assert_equal "pending", match_state(Match.new({}))
    assert_equal "pending", match_state(Match.new("stop" => [ 5 ]))
    assert_equal "draw", match_state(Match.new("stop" => [ 5 ] * 3, "love" => [ 5 ] * 3))
    assert_equal "love", match_state(Match.new("stop" => [ 5 ] * 3, "love" => [ 8 ] * 3))
  end

  private

  def pull(stop:, love:)
    rope_pull(Match.new("stop" => [ stop ] * 3, "love" => [ love ] * 3))
  end
end
