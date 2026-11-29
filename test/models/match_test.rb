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
    assert latest.reload.replaced?
    assert latest.moderated?
  end

  test "une visite remplacée ne revient pas si la plus récente est supprimée, modifiée ou refusée" do
    { destroy!: ->(visit) { visit.destroy! }, reject!: ->(visit) { visit.reject! }, revise: ->(visit) { assert visit.revise({ comment: "Précision" }) } }.each do |name, change|
      user = member("stop", name.to_s.delete("!"))
      old = counted_visit(user, @restaurant, created_at: 1.day.ago)
      pending = counted_visit(user, @restaurant, moderated: false)
      assert_equal [ 2, 3 ], missing, name
      assert_not old.reload.replaced?

      pending.approve!
      assert_equal [ 2, 3 ], missing, name
      assert old.reload.replaced?

      change.(pending)
      assert_equal [ 3, 3 ], missing, name
      old.approve!
      assert_equal [ 3, 3 ], missing, name
    end
  end

  test "une visite modifiée puis revalidée compte à nouveau, sauf si elle a été remplacée" do
    alice = users(:alice)
    visit = counted_visit(alice, @restaurant, created_at: 1.day.ago)
    assert visit.revise({ comment: "Précision" })
    assert_equal [ 3, 3 ], missing
    visit.approve!
    assert_equal [ 2, 3 ], missing

    assert visit.revise({ comment: "Encore" })
    newer = counted_visit(alice, @restaurant)
    visit.reload.approve!
    newer.destroy!
    assert_equal [ 3, 3 ], missing
  end

  test "deux visites validées, dans un ordre ou dans l'autre : la plus récente compte" do
    { "ancienne" => [ 0, 1 ], "recente" => [ 1, 0 ] }.each do |name, order|
      user = member("love", name)
      visits = [ 2, 1 ].map { |days| counted_visit(user, @restaurant, moderated: false, created_at: days.days.ago) }
      order.each { |index| visits[index].reload.approve! }
      assert_equal [ true, false ], visits.map { |visit| visit.reload.replaced? }, name
      assert_equal [ visits.last ], Visit.counted.where(user: user), name
    end
  end

  test "à la même seconde, la dernière enregistrée compte ; rien d'autre n'est remplacé" do
    alice, time = users(:alice), Time.current
    elsewhere = counted_visit(alice, restaurants(:bistrot), created_at: 1.day.ago)
    other = counted_visit(users(:bob), @restaurant, created_at: 1.day.ago)
    first, last = Array.new(2) { counted_visit(alice, @restaurant, moderated: false, created_at: time) }
    [ last, first ].each { |visit| visit.reload.approve! }
    assert_equal [ true, false, false, false ], [ first, last, elsewhere, other ].map { |visit| visit.reload.replaced? }
  end

  test "remplacer ne change pas la date de modification : une visite en attente reste modérable" do
    alice = users(:alice)
    old = counted_visit(alice, @restaurant, moderated: false, created_at: 1.day.ago)
    version = old.reload.review_version
    counted_visit(alice, @restaurant)
    assert old.reload.replaced?
    assert_equal version, old.review_version
  end

  test "une visite validée par la version d'avant remplace aussi quand elle est modifiée, refusée ou supprimée" do
    %i[destroy! reject!].each do |change|
      user = member("stop", change.to_s.delete("!"))
      old = counted_visit(user, @restaurant, created_at: 1.day.ago)
      newer = counted_visit(user, @restaurant, moderated: false)
      Visit.where(id: newer.id).update_all(moderated: true)
      assert_equal [ 2, 3 ], missing
      newer.reload.public_send(change)
      assert_equal [ 3, 3 ], missing, change
      assert old.reload.replaced?
    end
  end

  test "dans un restaurant, changer d'équipe remplace l'avis de l'ancienne" do
    alice = users(:alice)
    counted_visit(alice, @restaurant, created_at: 1.day.ago)
    alice.update_columns(team: "love")
    counted_visit(alice.reload, @restaurant).destroy!
    assert_equal [ 3, 3 ], missing
  end

  test "supprimer un compte supprime ses visites, remplacées ou non" do
    alice = users(:alice)
    counted_visit(alice, @restaurant, created_at: 1.day.ago)
    counted_visit(alice, @restaurant)
    alice.destroy!
    assert_equal [ 3, 3 ], missing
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
