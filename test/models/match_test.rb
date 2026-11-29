require "test_helper"

class MatchTest < ActiveSupport::TestCase
  setup { @restaurant = restaurants(:nouveau) }

  test "match nul si l'écart est inférieur à 0,5, sur les valeurs non arrondies" do
    { 66/10r => "draw", 65/10r => "love", 7 => "draw", 74/10r => "draw", 75/10r => "stop" }.each do |stop, advantage|
      assert_equal advantage, Match.new("stop" => [ stop ] * 3, "love" => [ 7 ] * 3).advantage, stop.to_s
    end
    assert_equal "draw", Match.new("stop" => [ 7, 7, 749/100r ], "love" => [ 7, 7, 6 ]).advantage # 7,16 et 6,67 : 0,497
    assert_equal "stop", Match.new("stop" => [ 8, 7, 6 ], "love" => [ 6, 6, 75/10r ]).advantage # 7 et 6,5
  end

  test "aucune visite : le match n'a pas commencé" do
    match = match_of(@restaurant)
    assert_not match.started?
    assert_nil match.advantage
    assert_equal [ 3, 3 ], [ match.missing("stop"), match.missing("love") ]
  end

  test "2 avis Stop et 5 Love : note Love, pas d'avantage" do
    2.times { |n| counted_visit(member("stop", "stop#{n}"), @restaurant) }
    5.times { |n| counted_visit(member("love", "love#{n}"), @restaurant, accompaniment: "speculoos", enthusiasm: 3, welcome: 3, ending: 3) }
    match = match_of(@restaurant)
    assert_equal [ nil, 10 ], [ match.score("stop"), match.score("love") ]
    assert_equal [ 1, 0 ], [ match.missing("stop"), match.missing("love") ]
    assert_nil match.advantage
  end

  test "pour chaque personne, seule sa dernière visite qui compte" do
    alice = users(:alice)
    counted_visit(alice, @restaurant, created_at: 2.days.ago, enthusiasm: 0, welcome: 0, ending: 0)
    latest = counted_visit(alice, @restaurant, created_at: 1.day.ago, enthusiasm: 3, welcome: 3, ending: 3)
    2.times { |n| counted_visit(member("stop", "stop#{n}"), @restaurant, enthusiasm: 3, welcome: 3, ending: 3) }
    assert_equal 7, match_of(@restaurant).score("stop")

    newer = counted_visit(alice, @restaurant, accompaniment: "speculoos", moderated: false)
    assert_equal 7, match_of(@restaurant).score("stop")
    newer.reject!
    assert_equal 7, match_of(@restaurant).score("stop")

    newer.approve!
    assert_operator match_of(@restaurant).score("stop"), :<, 7
    newer.destroy!
    latest.reject!
    assert_equal (3 + 7 + 7) / 3r, match_of(@restaurant).score("stop")
  end

  test "changer d'équipe : la dernière visite compte, dans l'équipe de sa création" do
    alice = users(:alice)
    counted_visit(alice, @restaurant, created_at: 1.day.ago)
    alice.update_columns(team: "love")
    assert_equal [ 2, 3 ], missing
    counted_visit(alice.reload, @restaurant)
    assert_equal [ 3, 2 ], missing
  end

  test "photo retirée par un admin : la visite sort du calcul, jusqu'à une nouvelle photo validée" do
    require_vips
    visit = counted_visit(users(:alice), @restaurant)
    assert_equal [ 2, 3 ], missing

    visit.ordered_photos.sole.destroy!
    assert_equal [ 3, 3 ], missing
    assert visit.reload.moderated?

    assert visit.revise({}, new_photos: [ upload ])
    assert_equal [ 3, 3 ], missing
    visit.approve!
    assert_equal [ 2, 3 ], missing
  end

  test "les anciennes visites ne comptent pas, même avec une photo" do
    visits(:petit_cafe_alice, :petit_cafe_bob).each { |visit| add_photo_record(visit) }
    assert_not match_of(restaurants(:petit_cafe)).started?
  end

  test "un match par restaurant publié, en une requête" do
    counted_visit(users(:alice), @restaurant)
    counted_visit(users(:alice), restaurants(:bistrot))
    restaurants = Restaurant.all.to_a
    matches = nil
    assert_queries_count(1) { matches = Match.for(restaurants) }
    assert_equal Restaurant.published.ids.sort, matches.keys.sort
    assert_equal [ @restaurant, restaurants(:bistrot) ].map(&:id).sort, matches.select { |_, match| match.started? }.keys.sort
  end

  private

  def match_of(restaurant)
    Match.for([ restaurant ]).fetch(restaurant.id)
  end

  def missing
    Scoring::TEAMS.map { |team| match_of(@restaurant).missing(team) }
  end
end
