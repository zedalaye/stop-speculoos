require "test_helper"

class RestaurantTest < ActiveSupport::TestCase
  def valid_restaurant(**attributes)
    Restaurant.new({ name: "Chez Paul", address: "5 rue Neuve, Lyon", latitude: 45.76, longitude: 4.83 }.merge(attributes))
  end

  test "un restaurant complet est valide" do
    assert valid_restaurant.valid?
  end

  test "le nom fait 2 à 100 caractères" do
    assert_not valid_restaurant(name: "").valid?
    assert_not valid_restaurant(name: "A").valid?
    assert_not valid_restaurant(name: "A" * 101).valid?
  end

  test "l'adresse et les coordonnées sont obligatoires" do
    assert_not valid_restaurant(address: "").valid?
    assert_not valid_restaurant(latitude: nil).valid?
    assert_not valid_restaurant(longitude: "nord").valid?
  end

  test "l'adresse et les coordonnées sont bornées" do
    assert_not valid_restaurant(address: "a" * 256).valid?
    [ 90.1, -90.1, 1e9, "NaN", "Infinity" ].each { |value| assert_not valid_restaurant(latitude: value).valid?, "latitude #{value}" }
    [ 180.1, -180.1, 1e9 ].each { |value| assert_not valid_restaurant(longitude: value).valid?, "longitude #{value}" }
    assert valid_restaurant(latitude: -90, longitude: 180).save

    restaurant = valid_restaurant(address: "a" * 256, latitude: 91)
    restaurant.valid?
    assert_equal [ "Adresse est trop longue (maximum 255 caractères)", "Latitude est hors limites (-90..90)" ], restaurant.errors.full_messages
  end

  test "un nouveau restaurant attend la modération" do
    restaurant = valid_restaurant
    restaurant.save!
    assert_not restaurant.moderated?
    assert_includes Restaurant.pending_moderation, restaurant
    assert_not_includes Restaurant.moderated, restaurant
  end

  test "visible_to : restaurants validés pour tous, les siens pour l'auteur, tout pour un admin" do
    pending = restaurants(:en_attente)
    2.times do
      assert_not_includes Restaurant.visible_to(nil), pending
      assert_not_includes Restaurant.visible_to(users(:bob)), pending
      assert_includes Restaurant.visible_to(users(:alice)), pending
      assert_includes Restaurant.visible_to(users(:diane)), pending
      pending.reject!
    end
    pending.approve!
    assert_includes Restaurant.visible_to(nil), pending
  end

  test "nom comparable : ni accents, ni casse, ni ponctuation, ni espaces" do
    { "L’Œuf  à la coque !" => "loeufalacoque", "CAFÉ-BAR" => "cafebar", "Ｃａｆé Bar" => "cafebar", "喫茶店・1" => "喫茶店1", "?!" => "" }.each do |name, comparable|
      assert_equal comparable, Restaurant.new(name: name).comparable_name, name
    end
  end

  test "distance à vol d'oiseau, y compris de part et d'autre du 180e méridien" do
    distance = ->(from, to) { Restaurant.new(latitude: from[0], longitude: from[1]).distance_to(Restaurant.new(latitude: to[0], longitude: to[1])) }
    assert_equal 0, distance.([ 45, 4 ], [ 45, 4 ])
    assert_in_delta 111_195, distance.([ 45, 4 ], [ 46, 4 ]), 1
    assert_in_delta 78_626, distance.([ 45, 4 ], [ 45, 5 ]), 5
    assert_in_delta 22.24, distance.([ 0, 179.9999 ], [ 0, -179.9999 ]), 0.01
    assert_in_delta 20_015_087, distance.([ 90, 0 ], [ -90, 0 ]), 1
  end

  test "doublons possibles : une requête, et rien pour un nom sans lettre ni chiffre" do
    nameless = Array.new(2) { valid_restaurant(name: "?!").tap(&:save!) }
    twins = [ "Chez Paul", "chez-paul" ].map { |name| valid_restaurant(name: name).tap(&:save!) }
    found = nil
    assert_queries_count(1) { found = Restaurant.possible_duplicates([ *nameless, twins.first ]) }
    assert_equal({ nameless.first.id => [], nameless.last.id => [], twins.first.id => [ twins.last ] }, found)
    assert_equal({}, Restaurant.possible_duplicates([]))
  end

  test "file d'attente : ni validés ni refusés" do
    assert_equal [ restaurants(:en_attente) ], Restaurant.pending_moderation
    restaurants(:en_attente).reject!
    assert_empty Restaurant.pending_moderation
    assert_equal :rejected, restaurants(:en_attente).status
  end

  test "supprimer un compte garde ses restaurants, sans auteur" do
    assert_no_difference -> { Restaurant.count } do
      users(:alice).destroy
    end
    assert_nil restaurants(:en_attente).reload.user
  end

  test "supprimer un restaurant supprime ses visites et réactions" do
    assert_difference -> { Visit.count } => -3, -> { Reaction.count } => -2 do
      restaurants(:petit_cafe).destroy
    end
  end
end
