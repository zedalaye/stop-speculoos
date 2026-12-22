require "test_helper"

# Points des équipes, recalculés depuis les visites (Scoreboard, barème de Scoring).
class ScoreboardTest < ActiveSupport::TestCase
  setup { @here, @there = restaurants(:nouveau), restaurants(:bistrot) }

  WELCOME = 10
  NO_BONUS = { enthusiasm: nil, welcome: nil, ending: nil }.freeze

  test "grand match : totaux gardés une minute, recalculés après une décision d'admin" do
    with_memory_cache do
      freeze_time do
        fan = member("stop", "patient")
        assert_equal 0, Scoreboard.global.total("stop")
        visit = counted_visit(fan, @here, accompaniment: "other", **NO_BONUS)
        assert_equal 0, Scoreboard.global.total("stop"), "encore en cache"
        travel 61.seconds
        assert_equal [ 7 + WELCOME ] * 2, [ Scoreboard.global.total("stop"), Scoreboard.global.recent("stop") ]

        visit.reject!
        ModerationAction.record!("reject", visit)
        assert_equal 0, Scoreboard.global.total("stop"), "aussitôt après la décision"
      end
    end
  end

  test "chaque visite acceptée rapporte selon le biscuit et l'équipe, et la bienvenue une fois par compte" do
    love, stop = member("love", "amour"), member("stop", "surprise")
    counted_visit(love, @here, accompaniment: "speculoos", **NO_BONUS, created_at: 2.days.ago) # 5
    counted_visit(love, @there, accompaniment: "nothing", **NO_BONUS)                          # 1
    counted_visit(stop, @here, accompaniment: "other", **NO_BONUS)                             # 7
    counted_visit(stop, @there, accompaniment: "speculoos", **NO_BONUS)                        # 0

    board = Scoreboard.global
    assert_equal 5 + 1 + WELCOME, board.total("love")
    assert_equal 7 + 0 + WELCOME, board.total("stop")
    assert_equal "stop", board.leader
    assert_equal 1, board.gap
  end

  test "bonus des réponses et de l'avis écrit, avec un compte" do
    fan = member("stop", "bavard")
    counted_visit(fan, @here, accompaniment: "other", enthusiasm: 0, welcome: 1, ending: nil, atmosphere: 2, comment: "a" * 30)
    assert_equal 7 + 1 + 1 + WELCOME, Scoreboard.global.total("stop")
  end

  test "pas de bonus en dessous des seuils : deux réponses, un avis de 29 caractères" do
    fan = member("stop", "discret")
    counted_visit(fan, @here, accompaniment: "other", enthusiasm: 0, welcome: 1, ending: nil, comment: "a" * 29)
    assert_equal 7 + WELCOME, Scoreboard.global.total("stop")
  end

  test "l'avis écrit compte en caractères, après le retrait des espaces autour" do
    fan = member("love", "accents")
    counted_visit(fan, @here, accompaniment: "nothing", **NO_BONUS, comment: "   #{"é" * 30}   ")
    assert_equal 1 + 1 + WELCOME, Scoreboard.global.total("love")
    assert_equal 2, Visit.last.points
  end

  test "la bienvenue va à l'équipe de la première visite acceptée, même après un changement d'équipe" do
    fan = member("love", "transfuge")
    counted_visit(fan, @here, accompaniment: "speculoos", **NO_BONUS, created_at: 3.days.ago)
    fan.update_columns(team: "stop", team_chosen_at: 40.days.ago)
    counted_visit(fan.reload, @there, accompaniment: "other", **NO_BONUS)

    board = Scoreboard.global
    assert_equal [ 5 + WELCOME, 7 ], [ board.total("love"), board.total("stop") ]
    assert_equal({ "love" => 15, "stop" => 7 }, Scoring::TEAMS.index_with { |team| Scoreboard.for_user(fan).total(team) })
  end

  test "visite refusée : ni points ni bienvenue ; la bienvenue reste s'il reste une autre visite" do
    seul, double = member("love", "seul"), member("love", "double")
    counted_visit(seul, @here, accompaniment: "speculoos", **NO_BONUS).reject!
    first = counted_visit(double, @here, accompaniment: "speculoos", **NO_BONUS, created_at: 2.days.ago)
    counted_visit(double, @there, accompaniment: "nothing", **NO_BONUS)
    assert_equal 5 + 1 + WELCOME, Scoreboard.global.total("love")

    first.reject!
    assert_equal 1 + WELCOME, Scoreboard.global.total("love")
    assert_equal 0, Scoreboard.for_user(seul).total("love")
  end

  test "visite supprimée, ou photo retirée : ses points et la bienvenue partent" do
    deleted, reported = member("stop", "efface"), member("stop", "signale")
    counted_visit(deleted, @here, accompaniment: "other", **NO_BONUS).destroy!
    visit = counted_visit(reported, @here, accompaniment: "other", **NO_BONUS)
    assert_equal 7 + WELCOME, Scoreboard.global.total("stop")

    visit.photos_attachments.each(&:delete)
    assert_equal 0, Scoreboard.global.total("stop")
    assert_not Scoreboard.global.started?
  end

  test "rien en attente, sans équipe, sans jour, ni dans un restaurant non publié" do
    counted_visit(member("love", "attente"), @here, accompaniment: "speculoos", moderated: false)
    Visit.where(id: counted_visit(member("love", "sansequipe"), @here)).update_all(team: nil)
    Visit.where(id: counted_visit(member("love", "sansjour"), @here)).update_all(visited_on: nil)
    counted_visit(member("love", "cache"), restaurants(:en_attente), accompaniment: "speculoos")
    visits(:petit_cafe_alice, :petit_cafe_bob).each { |visit| add_photo_record(visit) } # d'avant les équipes

    assert_not Scoreboard.global.started?
    assert_equal [ 0, 0 ], Scoring::TEAMS.map { |team| Scoreboard.global.total(team) }
    assert_equal "draw", Scoreboard.global.leader
  end

  test "chaque jour compte : revenir au même restaurant un autre jour rapporte encore, même remplacée" do
    fan = member("stop", "habitue")
    older = counted_visit(fan, @here, accompaniment: "other", **NO_BONUS, created_at: 2.days.ago)
    counted_visit(fan, @here, accompaniment: "nothing", **NO_BONUS, created_at: 1.day.ago)
    assert older.reload.replaced?

    assert_equal 7 + 4 + WELCOME, Scoreboard.global.total("stop")
  end

  test "sans compte : 1 point pour l'équipe choisie, sans biscuit, bonus ni bienvenue" do
    guest_visit("stop", @here, accompaniment: "other", enthusiasm: 2, welcome: 2, ending: 2, comment: "a" * 100)
    guest_visit("love", @here, accompaniment: "speculoos")
    guest_visit("love", @there, accompaniment: "speculoos", moderated: false)

    board = Scoreboard.global
    assert_equal [ 1, 1 ], [ board.total("stop"), board.total("love") ]
    assert_equal "draw", board.leader
  end

  test "un total peut passer sous zéro" do
    biscuit = Scoring::POINTS[:biscuit].merge("stop" => Scoring::POINTS[:biscuit]["stop"].merge("speculoos" => -30))
    with_points(Scoring::POINTS.merge(biscuit:)) do
      counted_visit(member("stop", "malchance"), @here, accompaniment: "speculoos", **NO_BONUS)
      assert_equal 1 - 30 + WELCOME, Scoreboard.global.total("stop")
      assert_equal "love", Scoreboard.global.leader
    end
  end

  test "le barème s'applique à tout l'historique : rien n'est stocké" do
    counted_visit(member("love", "historique"), @here, accompaniment: "speculoos", **NO_BONUS)
    assert_equal 15, Scoreboard.global.total("love")
    with_points(Scoring::POINTS.merge(welcome: 3)) { assert_equal 8, Scoreboard.global.total("love") }
  end

  test "la tendance : les points des derniers jours, bienvenue des nouveaux venus comprise" do
    ancien, nouveau = member("love", "ancien"), member("love", "nouveau")
    counted_visit(ancien, @here, accompaniment: "speculoos", **NO_BONUS, created_at: 10.days.ago)
    counted_visit(ancien, @there, accompaniment: "nothing", **NO_BONUS, created_at: 2.days.ago)
    counted_visit(nouveau, @here, accompaniment: "speculoos", **NO_BONUS, created_at: 1.day.ago)

    board = Scoreboard.global
    assert_equal 5 + WELCOME + 1 + 5 + WELCOME, board.total("love")
    assert_equal 1 + 5 + WELCOME, board.recent("love")
    assert_equal 0, board.recent("stop")
  end

  test "deux requêtes, quel que soit le nombre de visites" do
    3.times { |n| counted_visit(member("love", "fan#{n}"), @here, accompaniment: "speculoos") }
    guest_visit("stop", @there)
    assert_queries_count(2) { Scoreboard.tally(Visit.earning) }
  end

  private

  # Change le barème le temps du bloc. Les tests parallèles sont des processus.
  def with_points(points)
    previous = Scoring::POINTS
    silence_warnings { Scoring.const_set(:POINTS, points) }
    yield
  ensure
    silence_warnings { Scoring.const_set(:POINTS, previous) }
  end

  def with_memory_cache
    before = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    yield
  ensure
    Rails.cache = before
  end
end
