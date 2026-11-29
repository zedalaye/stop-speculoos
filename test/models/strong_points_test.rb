require "test_helper"

class StrongPointsTest < ActiveSupport::TestCase
  setup { @restaurant = restaurants(:nouveau) }

  # [ nombre de réponses, somme des réponses (0 à 3) ] par question, dans l'ordre de Scoring.
  test "au moins 3 réponses et 7/10 ou plus, les deux meilleures" do
    assert_equal [], best([ 2, 6 ]) # 10/10, mais 2 réponses
    assert_equal [ :enthusiasm ], best([ 3, 9 ])
    assert_equal [ :enthusiasm ], best([ 10, 21 ]) # 7 exactement
    assert_equal [], best([ 100, 209 ]) # 6,97 : pas d'arrondi
    assert_equal [ :welcome, :atmosphere ], best([ 4, 9 ], [ 4, 10 ], [ 4, 11 ], [ 4, 8 ])
    assert_equal [ :enthusiasm, :atmosphere ], best([ 3, 9 ], [ 3, 9 ], [ 3, 9 ]) # égalité : ordre des questions
    assert_equal [], StrongPoints.best([])
  end

  test "toutes équipes confondues ; « Je ne sais pas » n'est pas une réponse" do
    counted_visit(member("stop", "stop1"), @restaurant, enthusiasm: 3, welcome: 3, ending: 0, atmosphere: 3)
    counted_visit(member("stop", "stop2"), @restaurant, enthusiasm: 3, welcome: 2, ending: 0, atmosphere: 3)
    counted_visit(member("love", "love1"), @restaurant, enthusiasm: 3, welcome: 2, ending: 0, atmosphere: nil)
    assert_equal [ :enthusiasm, :welcome ], points
  end

  test "le biscuit n'en est jamais un" do
    3.times { |n| counted_visit(member("love", "love#{n}"), @restaurant, accompaniment: "speculoos", enthusiasm: 0, welcome: 0, ending: 0) }
    assert_equal [], points
  end

  test "les visites comptées comme dans Match : la dernière validée de chaque personne" do
    people = 3.times.map { |n| member("stop", "stop#{n}") }
    people.each { |person| counted_visit(person, @restaurant, created_at: 2.days.ago, enthusiasm: 3, welcome: 0, ending: 0) }
    assert_equal [ :enthusiasm ], points

    # En attente ou sans photo : l'ancienne compte toujours.
    counted_visit(people.first, @restaurant, enthusiasm: 0, welcome: 3, ending: 3, moderated: false)
    Visit.create!(user: people.first, restaurant: @restaurant, moderated: true, **rated(enthusiasm: 0))
    assert_equal [ :enthusiasm ], points

    # Validée : seule la dernière compte, et les anciennes réponses ne s'ajoutent pas.
    people.each { |person| counted_visit(person, @restaurant, enthusiasm: 0, welcome: 3, ending: 0) }
    assert_equal [ :welcome ], points
  end

  test "deux visites d'une même personne ne font pas 3 réponses" do
    alice = users(:alice)
    counted_visit(alice, @restaurant, created_at: 1.day.ago, enthusiasm: 3)
    counted_visit(alice, @restaurant, enthusiasm: 3)
    counted_visit(users(:bob), @restaurant, enthusiasm: 3)
    assert_equal [], points
  end

  test "une requête pour tous les restaurants publiés" do
    3.times { |n| counted_visit(member("stop", "stop#{n}"), @restaurant, enthusiasm: 3) }
    restaurants = Restaurant.all.to_a
    found = nil
    assert_queries_count(1) { found = StrongPoints.for(restaurants) }
    assert_equal Restaurant.published.ids.sort, found.keys.sort
    assert_equal [ :enthusiasm ], found.fetch(@restaurant.id)
    assert_equal [], found.fetch(restaurants(:bistrot).id)
  end

  private

  def best(*totals)
    StrongPoints.best(totals)
  end

  def points
    StrongPoints.for([ @restaurant ]).fetch(@restaurant.id)
  end
end
