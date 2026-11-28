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

  test "pourcentage sans speculoos calculé sur les seules visites modérées" do
    assert_equal 100, restaurants(:petit_cafe).speculoos_free_percentage
    assert_equal 0, restaurants(:brasserie).speculoos_free_percentage
    assert_equal 67, restaurants(:bistrot).speculoos_free_percentage
  end

  test "décompte des seules visites validées" do
    assert_equal({ total: 2, with_speculoos: 0, without_speculoos: 2 }, restaurants(:petit_cafe).visit_statistics)
    assert_equal({ total: 3, with_speculoos: 1, without_speculoos: 2 }, restaurants(:bistrot).visit_statistics)
    assert_equal({ total: 0, with_speculoos: 0, without_speculoos: 0 }, restaurants(:nouveau).visit_statistics)
  end

  test "couleur du marqueur : vert, rouge ou orange" do
    assert_equal "green", restaurants(:petit_cafe).marker_color
    assert_equal "red", restaurants(:brasserie).marker_color
    assert_equal "orange", restaurants(:bistrot).marker_color
  end

  # Comportement actuel : sans visite modérée, le restaurant apparaît en rouge
  # (0 %), comme s'il servait toujours des speculoos.
  test "sans visite modérée, 0 % et marqueur rouge" do
    assert_equal 0, restaurants(:nouveau).speculoos_free_percentage
    assert_equal "red", restaurants(:nouveau).marker_color
  end

  test "supprimer un restaurant supprime ses visites et réactions" do
    assert_difference -> { Visit.count } => -3, -> { Reaction.count } => -2 do
      restaurants(:petit_cafe).destroy
    end
  end
end
