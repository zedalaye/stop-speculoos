require "test_helper"

class Admin::RestaurantsControllerTest < ActionDispatch::IntegrationTest
  setup { @restaurant = restaurants(:en_attente) }

  test "la modération demande d'être connecté" do
    get admin_restaurants_path
    assert_redirected_to sign_in_path

    %i[approve reject].each do |decision|
      patch decision_path(decision), params: { version: @restaurant.review_version }
      assert_redirected_to sign_in_path
    end
    assert_equal :pending, @restaurant.reload.status
  end

  test "la modération n'existe pas pour un compte ordinaire, même auteur du restaurant" do
    [ users(:alice), users(:bob) ].each do |user|
      sign_in_as user
      get admin_restaurants_path
      assert_response :not_found

      %i[approve reject].each do |decision|
        patch decision_path(decision), params: { version: @restaurant.review_version }
        assert_response :not_found
      end
      assert_equal :pending, @restaurant.reload.status
      delete sign_out_path
    end
  end

  test "la file liste les seuls restaurants en attente, le plus ancien d'abord" do
    older = Restaurant.create!(name: "Plus ancien", address: "Lille", latitude: 50.6, longitude: 3.06, created_at: 1.year.ago)
    rejected = Restaurant.create!(name: "Refusé", address: "Lille", latitude: 50.6, longitude: 3.06, rejected_at: Time.current)

    sign_in_as users(:diane)
    get admin_restaurants_path
    assert_response :success
    assert_select "#pending-count", "2 restaurants en attente"
    assert_equal [ older, @restaurant ].map { |restaurant| "restaurant_#{restaurant.id}" }, css_select("#moderation-queue [id^=restaurant_]").pluck("id")
    assert_select "#restaurant_#{rejected.id}", count: 0
    assert_select "#restaurant_#{older.id}", text: /auteur inconnu/
    assert_select "#restaurant_#{@restaurant.id}", text: /alice/
    assert_select "#restaurant_#{@restaurant.id} a[href^='https://www.openstreetmap.org/'][rel='noopener noreferrer']"
    assert_select "form[action=?] input[name=version][value=?]", decision_path(:approve), @restaurant.review_version
    assert_select "form[action=?] input[name=version][value=?]", decision_path(:reject), @restaurant.review_version
  end

  test "approuver publie le restaurant" do
    sign_in_as users(:diane)
    patch decision_path(:approve), params: { version: @restaurant.review_version }
    assert_redirected_to admin_restaurants_path
    assert_equal "Restaurant approuvé.", flash[:notice]
    delete sign_out_path

    get restaurant_path(@restaurant)
    assert_response :success
  end

  test "refuser conserve le restaurant sans le publier, puis il peut être approuvé" do
    sign_in_as users(:diane)
    assert_no_difference -> { Restaurant.count } do
      patch decision_path(:reject), params: { version: @restaurant.review_version }
    end
    assert_equal "Restaurant refusé.", flash[:notice]
    assert_equal :rejected, @restaurant.reload.status

    patch decision_path(:approve), params: { version: @restaurant.review_version }
    assert_equal :approved, @restaurant.reload.status
  end

  test "un restaurant publié peut être retiré" do
    restaurant = restaurants(:bistrot)
    sign_in_as users(:diane)
    patch reject_admin_restaurant_path(restaurant), params: { version: restaurant.review_version }
    assert_equal :rejected, restaurant.reload.status
  end

  test "la décision est refusée si le restaurant a changé depuis l'affichage" do
    seen = @restaurant.review_version
    @restaurant.update!(name: "Nom jamais relu")

    sign_in_as users(:diane)
    [ { version: seen }, {} ].each do |params|
      patch decision_path(:approve), params: params
      assert_redirected_to admin_restaurants_path
      assert_match(/a changé/, flash[:alert])
    end
    assert_equal :pending, @restaurant.reload.status
  end

  test "restaurant inconnu : 404 ; file vide ; nom échappé ; anglais" do
    sign_in_as users(:diane)
    patch approve_admin_restaurant_path(id: 0), params: { version: "x" }
    assert_response :not_found

    @restaurant.update!(name: "<script>alert(1)</script>")
    get admin_restaurants_path, headers: { "Accept-Language" => "en" }
    assert_select "#pending-count", "1 pending restaurant"
    assert_select "main script", count: 0
    assert_no_match(/translation[ _]missing/i, response.body)

    @restaurant.reject!
    get admin_restaurants_path
    assert_select "#pending-count", "Aucun restaurant en attente."
  end

  private

  def decision_path(decision)
    polymorphic_path([ :admin, @restaurant ], action: decision)
  end
end
