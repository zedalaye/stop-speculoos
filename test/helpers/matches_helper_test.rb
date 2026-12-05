require "test_helper"

class MatchesHelperTest < ActionView::TestCase
  # Un tableau de points tout fait, sans base : seuls les totaux comptent ici.
  Board = Struct.new(:totals) do
    def total(team) = totals.fetch(team, 0)
    def started? = totals.values.any?(&:nonzero?)
    def leader = total("stop") == total("love") ? "draw" : Scoring::TEAMS.max_by { |team| total(team) }
    def gap = (total("stop") - total("love")).abs
  end

  test "la corde glisse vers l'équipe en tête, selon sa part des points, jusqu'à un plafond" do
    # Stop à gauche (négatif), Love à droite.
    assert_equal(-10, pull(stop: 12, love: 9)) # 3 sur 21
    assert_equal 35, pull(stop: 10, love: 30)
    assert_equal 70, pull(stop: 0, love: 10)
    assert_equal(-70, pull(stop: 10, love: 0))
    assert_equal 70, pull(stop: -5, love: 5) # sous zéro : la corde reste dans la scène
  end

  test "corde au milieu : égalité, ou aucun point" do
    assert_equal 0, pull(stop: 7, love: 7)
    assert_equal 0, pull(stop: 0, love: 0)
  end

  test "l'état et le libellé du grand match : équipe en tête et son avance, égalité, ou coup d'envoi" do
    assert_equal [ "pending", "Le grand match commence : la première tasse acceptée ouvre le score !" ], state_and_label(stop: 0, love: 0)
    assert_equal [ "draw", "Égalité parfaite, tout reste à jouer !" ], state_and_label(stop: 4, love: 4)
    assert_equal [ "love", "Love Speculoos mène le grand match, d'un point !" ], state_and_label(stop: 4, love: 5)
    assert_equal [ "stop", "Stop Speculoos mène le grand match, de 12 points !" ], state_and_label(stop: 13, love: 1)
  end

  test "les points avec leur signe, et le dernier biscuit vu" do
    assert_equal [ "−1", "0", "12" ], [ -1, 0, 12 ].map { |points| points_value(points) }
    assert_equal({ state: "pending", label: "Pas encore de tasse ici" }, biscuit_summary(nil))
    assert_equal({ state: "other", label: "Dernière tasse : avec autre chose" }, biscuit_summary(Visit.new(accompaniment: "other")))
  end

  private

  def pull(stop:, love:)
    rope_pull(Board.new({ "stop" => stop, "love" => love }))
  end

  def state_and_label(stop:, love:)
    board = Board.new({ "stop" => stop, "love" => love })
    [ match_state(board), grand_match_label(board) ]
  end
end
