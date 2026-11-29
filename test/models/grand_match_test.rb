require "test_helper"

# Match.global : toutes les visites qui comptent, tous restaurants publiés confondus.
class GrandMatchTest < ActiveSupport::TestCase
  setup { @here, @there = restaurants(:nouveau), restaurants(:bistrot) }

  # 10/10 et 4/10 dans l'équipe Love.
  BEST = { accompaniment: "speculoos", enthusiasm: 3, welcome: 3, ending: 3 }.freeze
  CARE_ONLY = { accompaniment: "nothing", enthusiasm: 3, welcome: 3, ending: 3 }.freeze

  test "moyenne de toutes les visites, pas des notes des restaurants" do
    3.times { |n| counted_visit(member("love", "ici#{n}"), @here, **BEST) }
    counted_visit(member("love", "ailleurs"), @there, **CARE_ONLY)

    match = Match.global
    assert_equal 4, match.count("love")
    assert_equal Rational(34, 4), match.score("love") # une moyenne par restaurant ferait 7
    assert_equal [ nil, 3 ], [ match.score("stop"), match.missing("stop") ]
    assert_nil match.advantage
  end

  test "les avis de plusieurs restaurants font une note, même sans note dans aucun" do
    [ @here, @there, restaurants(:brasserie) ].each_with_index { |place, n| counted_visit(member("love", "love#{n}"), place, **BEST) }

    assert_equal 10, Match.global.score("love")
    assert_nil Match.for([ @here ]).fetch(@here.id).score("love")
  end

  test "ni visite non validée, ni sans photo, ni sans équipe, ni dans un restaurant non publié" do
    counted_visit(member("love", "attente"), @here, **BEST, moderated: false)
    counted_visit(member("love", "refusee"), @here, **BEST).reject!
    Visit.create!(user: member("love", "sansphoto"), restaurant: @here, moderated: true, **rated(**BEST))
    Visit.where(id: counted_visit(member("love", "sansequipe"), @here, **BEST)).update_all(team: nil)
    counted_visit(member("love", "cache"), restaurants(:en_attente), **BEST)
    refused = Restaurant.create!(name: "Refusé", address: "Ailleurs", latitude: 1, longitude: 1)
    counted_visit(member("love", "chezrefuse"), refused, **BEST)
    refused.reject!
    visits(:petit_cafe_alice, :petit_cafe_bob).each { |visit| add_photo_record(visit) } # d'avant les équipes

    match = Match.global
    assert_not match.started?
    assert_equal [ 0, 0 ], counts(match)
  end

  test "pour chaque personne, sa dernière visite dans chaque restaurant" do
    fan = member("love", "fidele")
    counted_visit(fan, @here, **CARE_ONLY, created_at: 2.days.ago)
    counted_visit(fan, @here, **BEST, created_at: 1.day.ago)
    counted_visit(fan, @there, **CARE_ONLY)
    2.times { |n| counted_visit(member("love", "autre#{n}"), @here, **BEST) }
    counted_visit(fan, @here, **CARE_ONLY, moderated: false) # en attente : la précédente reste

    match = Match.global
    assert_equal 4, match.count("love")
    assert_equal Rational(34, 4), match.score("love") # 10 + 4 + 10 + 10
  end

  # Stop, « Autre chose » très bon : 10 avec 5 réponses « Énormément », 9,2 avec une des
  # cinq à « Pas vraiment ». Les moyennes valent 9,6 (4 avis) puis 9,5 (8 avis).
  test "écart de 0,4 sur toutes les visites : match nul ; de 0,5 : une équipe mène" do
    3.times { |n| counted_visit(member("love", "love#{n}"), @here, **BEST) }
    stop = ->(name, place, last) do
      counted_visit(member("stop", name), place, accompaniment: "other", accompaniment_rating: 3,
        enthusiasm: 3, atmosphere: 3, welcome: 3, attentiveness: 3, ending: last)
    end

    [ 3, 3, 0, 0 ].each_with_index { |last, n| stop.("quatre#{n}", n.even? ? @here : @there, last) }
    assert_equal [ 96/10r, "draw" ], [ Match.global.score("stop"), Match.global.advantage ]

    Visit.where(team: "stop").destroy_all
    [ 3, 3, 3, 0, 0, 0, 0, 0 ].each_with_index { |last, n| stop.("huit#{n}", n.even? ? @here : @there, last) }
    assert_equal [ 95/10r, "love" ], [ Match.global.score("stop"), Match.global.advantage ]
  end

  test "2 avis d'un côté : la note de l'autre équipe seulement" do
    2.times { |n| counted_visit(member("stop", "stop#{n}"), @here) }
    3.times { |n| counted_visit(member("love", "love#{n}"), @there, **BEST) }

    match = Match.global
    assert_equal [ nil, 10 ], [ match.score("stop"), match.score("love") ]
    assert_equal [ 1, 0 ], [ match.missing("stop"), match.missing("love") ]
    assert_nil match.advantage
  end

  test "trois avis d'une personne dans trois restaurants ne font pas une note" do
    places = [ @here, @there, restaurants(:brasserie) ]
    fan = member("love", "fan")
    places.each { |place| counted_visit(fan, place, **BEST) }
    assert_equal [ 3, nil, 2 ], love_state

    counted_visit(member("love", "deux"), @here, **BEST)
    assert_equal [ 4, nil, 1 ], love_state
    counted_visit(member("love", "trois"), @here, **CARE_ONLY)
    assert_equal [ 5, Rational(44, 5), 0 ], love_state # la moyenne de tous les avis
  end

  test "une personne qui change d'équipe compte dans chacune" do
    fan = member("love", "girouette")
    counted_visit(fan, @here, **BEST)
    fan.update_columns(team: "stop")
    counted_visit(fan.reload, @there)
    assert_equal [ 2, 2 ], Scoring::TEAMS.map { |team| Match.global.missing(team) }
  end

  test "aucune visite" do
    match = Match.global
    assert_not match.started?
    assert_nil match.advantage
    assert_equal [ 3, 3 ], [ match.missing("stop"), match.missing("love") ]
  end

  test "une seule requête, quel que soit le nombre de restaurants et de visites" do
    assert_queries_count(1) { Match.global }
    [ @here, @there, restaurants(:brasserie) ].each_with_index do |place, n|
      counted_visit(member("love", "love#{n}"), place, **BEST)
      counted_visit(member("stop", "stop#{n}"), place)
    end
    assert_queries_count(1) { assert_equal [ 3, 3 ], counts(Match.global) }
  end

  private

  def love_state
    match = Match.global
    [ match.count("love"), match.score("love"), match.missing("love") ]
  end

  def counts(match)
    Scoring::TEAMS.map { |team| match.count(team) }
  end
end
