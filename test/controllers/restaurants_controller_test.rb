require "test_helper"

class RestaurantsControllerTest < ActionDispatch::IntegrationTest
  test "la page d'accueil affiche la carte et la liste des restaurants" do
    get root_path
    assert_response :success

    # Conteneur de la carte Leaflet (app/javascript/controllers/map_controller.js),
    # qui charge ses marqueurs depuis l'API JSON.
    assert_select "[data-controller=map][data-map-url-value=?]", restaurants_path(format: :json)
    assert_select "#restaurants-list [id^=restaurant_]", count: Restaurant.count
    assert_select "#restaurant_#{restaurants(:petit_cafe).id}", text: /Le Petit Café/
  end

  test "un visiteur ne voit pas le bouton d'ajout, une personne connectée le voit" do
    get root_path
    assert_select "a[href=?]", new_restaurant_path, count: 0

    sign_in_as users(:alice)
    get root_path
    assert_select "a[href=?][data-turbo-frame=modal]", new_restaurant_path
  end

  test "sans restaurant, la page affiche un état vide" do
    Restaurant.destroy_all
    get root_path
    assert_response :success
    assert_select "#empty-state"
    assert_select "#restaurants-list", count: 0
  end

  test "l'API JSON de la carte renvoie position, couleur et pourcentage" do
    get restaurants_path(format: :json)
    assert_response :success
    assert_equal "application/json", response.media_type

    markers = response.parsed_body.index_by { |r| r["name"] }
    assert_equal Restaurant.count, markers.size

    petit_cafe = markers.fetch("Le Petit Café")
    assert_equal %w[address id latitude longitude marker_color name speculoos_free_percentage], petit_cafe.keys.sort
    assert_equal "green", petit_cafe["marker_color"]
    assert_equal 100, petit_cafe["speculoos_free_percentage"]
    assert_in_delta 45.767, petit_cafe["latitude"].to_f, 0.0001
    assert_in_delta 4.834, petit_cafe["longitude"].to_f, 0.0001

    assert_equal "red", markers.fetch("Brasserie du Coin")["marker_color"]
    assert_equal "orange", markers.fetch("Bistrot Mixte")["marker_color"]
  end

  test "le formulaire d'ajout est réservé aux personnes connectées" do
    get new_restaurant_path
    assert_redirected_to sign_in_path

    assert_no_difference -> { Restaurant.count } do
      post restaurants_path, params: { restaurant: { name: "Intrus", address: "Ailleurs", latitude: 1, longitude: 1 } }
    end
    assert_redirected_to sign_in_path
  end

  test "le formulaire d'ajout s'affiche dans la modale" do
    sign_in_as users(:alice)
    get new_restaurant_path
    assert_response :success
    assert_select "turbo-frame#modal form[action=?]", restaurants_path
    assert_select "input[type=hidden][name='restaurant[latitude]']"
    assert_select "input[type=hidden][name='restaurant[longitude]']"
  end

  test "ajout d'un restaurant (HTML) : créé en attente de modération" do
    sign_in_as users(:alice)
    assert_difference -> { Restaurant.count } do
      post restaurants_path, params: { restaurant: restaurant_params }
    end
    assert_redirected_to restaurants_path
    assert_not Restaurant.order(:created_at).last.moderated?
  end

  test "le champ moderated n'est pas modifiable par le formulaire" do
    sign_in_as users(:alice)
    post restaurants_path, params: { restaurant: restaurant_params.merge(moderated: true) }
    assert_not Restaurant.order(:created_at).last.moderated?
  end

  test "ajout d'un restaurant (Turbo Stream) : ferme la modale et ajoute la carte à la liste" do
    sign_in_as users(:alice)
    post restaurants_path, params: { restaurant: restaurant_params }, as: :turbo_stream
    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream[action=update][target=modal]"
    assert_select "turbo-stream[action=prepend][target=restaurants-list]"
    assert_select "turbo-stream[action=prepend][target=flash-messages]"
  end

  test "ajout invalide : formulaire réaffiché avec les erreurs" do
    sign_in_as users(:alice)
    assert_no_difference -> { Restaurant.count } do
      post restaurants_path, params: { restaurant: restaurant_params.merge(name: "", latitude: "") }
    end
    assert_response :unprocessable_entity
    assert_select "turbo-frame#modal form"
  end

  private

  def restaurant_params
    { name: "Café des Arts", address: "6 rue des Arts, 31000 Toulouse", latitude: "43.6045", longitude: "1.4440" }
  end
end
