require "test_helper"

# Identifiant Google du lieu (unique quand il existe) et région déduite à l'enregistrement.
class RestaurantPlaceAndRegionTest < ActiveSupport::TestCase
  test "la région est déduite de l'adresse à chaque enregistrement, jamais reprise d'ailleurs" do
    restaurant = Restaurant.create!(name: "Chez Léa", address: "1 Pl. du Marché, 69001 Lyon, France", latitude: 45, longitude: 4, region: "corse")
    assert_equal "auvergne-rhone-alpes", restaurant.region

    restaurant.update!(address: "Rue Neuve 1, 1000 Bruxelles, Belgique")
    assert_nil restaurant.region
  end

  test "un restaurant ajouté par l'ancienne version, sans région, la reçoit à sa validation" do
    restaurant = restaurants(:en_attente)
    restaurant.update_columns(region: nil)
    restaurant.approve!
    assert_equal "occitanie", restaurant.reload.region
  end

  test "une région inconnue des traductions est refusée" do
    restaurant = restaurants(:nouveau)
    restaurant.region = "atlantide"
    assert_not restaurant.valid?
  end

  test "l'identifiant du lieu : lettres, chiffres, - et _, 255 au plus ; vide, il n'y en a pas" do
    restaurant = restaurants(:nouveau)
    [ "ChIJN1t_tDeuEmsRUsoyG83frY4", "EicxMyBNYXJrZXQ-U3Q", "a" * 255 ].each do |id|
      restaurant.google_place_id = id
      assert restaurant.valid?, id
    end
    [ "ChIJ x", "<script>", "a/b", "é", "a" * 256, "Ch\nIJ" ].each do |id|
      restaurant.google_place_id = id
      assert_not restaurant.valid?, id.inspect
    end
    restaurant.google_place_id = "  "
    assert_nil restaurant.google_place_id
    restaurant.google_place_id = " ChIJabc "
    assert_equal "ChIJabc", restaurant.google_place_id
  end

  test "un lieu n'est qu'à un restaurant ; plusieurs restaurants sans lieu" do
    restaurants(:nouveau).update!(google_place_id: "ChIJunique")
    assert_raises(ActiveRecord::RecordNotUnique) { restaurants(:bistrot).update!(google_place_id: "ChIJunique") }
    assert_operator Restaurant.where(google_place_id: nil).count, :>, 1
  end

  test "un restaurant refusé libère son lieu ; validé de nouveau, il ne le reprend pas" do
    restaurant = restaurants(:en_attente)
    restaurant.update!(google_place_id: "ChIJlibre")
    restaurant.reject!
    assert_nil restaurant.reload.google_place_id
    restaurants(:nouveau).update!(google_place_id: "ChIJlibre")

    restaurant.approve!
    assert_nil restaurant.reload.google_place_id
    assert_raises(ActiveRecord::RecordInvalid) { restaurant.update!(google_place_id: "ChIJ x") }
  end

  test "proche : à moins de DUPLICATE_DISTANCE, positions connues" do
    restaurant = restaurants(:en_attente) # 43.604, 1.444
    assert restaurant.near?(Restaurant.new(latitude: 43.6050, longitude: 1.4440)) # 111 m
    assert_not restaurant.near?(Restaurant.new(latitude: 43.6055, longitude: 1.4440)) # 167 m
    assert_not restaurant.near?(Restaurant.new(latitude: nil, longitude: 1.444))
  end

  test "lien Google Maps du lieu, sans lieu aucun lien" do
    restaurant = restaurants(:nouveau)
    assert_nil restaurant.google_maps_url
    restaurant.google_place_id = "ChIJ_a-b"
    assert_equal "https://www.google.com/maps/place/?q=place_id:ChIJ_a-b", restaurant.google_maps_url
  end
end
