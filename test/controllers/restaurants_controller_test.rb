require "test_helper"

class RestaurantsControllerTest < ActionDispatch::IntegrationTest
  test "la page d'accueil affiche la carte et la liste des restaurants" do
    get root_path
    assert_response :success

    # Conteneur de la carte Leaflet (app/javascript/controllers/map_controller.js),
    # qui charge ses marqueurs depuis l'API JSON.
    assert_select "[data-controller=map][data-map-url-value=?]", restaurants_path(format: :json)
    assert_select "#restaurants-list [id^=restaurant_]", count: Restaurant.moderated.count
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
    assert_equal Restaurant.moderated.count, markers.size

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
    restaurant = Restaurant.order(:created_at).last
    assert_equal :pending, restaurant.status
    assert_equal users(:alice), restaurant.user
  end

  test "ni l'état ni l'auteur ne se choisissent dans le formulaire" do
    sign_in_as users(:alice)
    post restaurants_path, params: { restaurant: restaurant_params.merge(moderated: true, user_id: users(:bob).id, rejected_at: Time.current) }
    restaurant = Restaurant.order(:created_at).last
    assert_equal :pending, restaurant.status
    assert_equal users(:alice), restaurant.user
  end

  test "un restaurant en attente ou refusé est masqué au public : liste, carte, fiche, visites" do
    restaurant = restaurants(:en_attente)
    visit = Visit.create!(user: users(:alice), restaurant: restaurant, has_speculoos: false, moderated: true)

    2.times do
      [ nil, users(:bob) ].each do |user|
        sign_in_as user if user
        assert_not_listed restaurant
        get restaurant_path(restaurant)
        assert_response :not_found
        get visit_path(visit)
        assert_response :not_found
        delete sign_out_path if user
      end

      [ users(:alice), users(:diane) ].each do |user|
        sign_in_as user
        get root_path
        assert_select "#restaurant_#{restaurant.id}", text: /En attente de modération|Refusé/
        get restaurants_path(format: :json)
        assert_includes response.parsed_body.pluck("id"), restaurant.id
        get restaurant_path(restaurant)
        assert_response :success
        assert_select "#restaurant-status", /En attente de modération|Refusé/
        get visit_path(visit)
        assert_response :success
        assert_select "#restaurant-status"
        delete sign_out_path
      end
      restaurant.reject!
    end

    restaurant.approve!
    get root_path
    assert_select "#restaurant_#{restaurant.id}"
    get restaurant_path(restaurant)
    assert_response :success
    assert_select "#restaurant-status", count: 0
    assert_select "#visit_#{visit.id}"
    get visit_path(visit)
    assert_response :success
  end

  test "un restaurant en attente sans auteur n'est visible que des admins" do
    restaurant = restaurants(:en_attente)
    restaurant.update!(user: nil)
    sign_in_as users(:alice)
    assert_not_listed restaurant
    get restaurant_path(restaurant)
    assert_response :not_found
    delete sign_out_path

    sign_in_as users(:diane)
    get restaurant_path(restaurant)
    assert_response :success
  end

  test "restaurant retiré : l'auteur d'une visite la garde, sans lien vers la fiche" do
    visit = visits(:bistrot_bob)
    visit.restaurant.reject!

    get visit_path(visit)
    assert_response :not_found

    sign_in_as users(:bob)
    get visit_path(visit)
    assert_response :success
    assert_select "h1", "Bistrot Mixte"
    assert_select "h1 a", count: 0
    get visits_path
    assert_select "#my-visits", text: /n'est pas publié/
  end

  test "seuls les admins ont les boutons de modération sur la fiche" do
    restaurant = restaurants(:en_attente)
    sign_in_as users(:alice)
    get restaurant_path(restaurant)
    assert_select "form[action=?]", approve_admin_restaurant_path(restaurant), count: 0
    delete sign_out_path

    sign_in_as users(:diane)
    get restaurant_path(restaurant)
    assert_select "form[action=?]", approve_admin_restaurant_path(restaurant)
    assert_select "form[action=?]", reject_admin_restaurant_path(restaurant)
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

  test "la fiche affiche les statistiques et les seules visites validées" do
    get restaurant_path(restaurants(:bistrot))
    assert_response :success
    assert_select "h1", "Bistrot Mixte"
    assert_select "#statistics", text: /67 % sans speculoos.*3 visites validées.*2 sans speculoos.*1 avec speculoos/m
    assert_select "#visits-list [id^=visit_]", count: 3

    get restaurant_path(restaurants(:petit_cafe))
    assert_select "#visits-list [id^=visit_]", count: 2
    assert_select "#visit_#{visits(:petit_cafe_alice).id}", text: /Un carré de chocolat noir, parfait\./
    assert_select "#visit_#{visits(:petit_cafe_en_attente).id}", count: 0
  end

  test "la fiche n'affiche pas les visites en attente, même à leur auteur" do
    sign_in_as users(:bob)
    get restaurant_path(restaurants(:petit_cafe))
    assert_select "#visit_#{visits(:petit_cafe_en_attente).id}", count: 0
  end

  test "la fiche échappe le commentaire des visites" do
    visits(:petit_cafe_alice).update!(comment: "<script>alert(1)</script>")
    get restaurant_path(restaurants(:petit_cafe))
    assert_select "#visits-list script", count: 0
    assert_includes response.body, "&lt;script&gt;alert(1)&lt;/script&gt;"
  end

  test "la fiche d'un restaurant sans visite s'affiche sans pourcentage" do
    get restaurant_path(restaurants(:nouveau))
    assert_response :success
    assert_select "#statistics", text: /Aucune visite validée/
    assert_select "#statistics", text: /%/, count: 0
    assert_select "#visits-list", count: 0
  end

  test "le bouton d'ajout de visite est réservé aux personnes connectées" do
    path = new_restaurant_visit_path(restaurants(:bistrot))
    get restaurant_path(restaurants(:bistrot))
    assert_select "a[href=?]", path, count: 0
    assert_select "main a[href=?]", sign_in_path

    sign_in_as users(:alice)
    get restaurant_path(restaurants(:bistrot))
    assert_select "a[href=?]", path, text: "Ajouter une visite"
  end

  test "la fiche est traduite en anglais" do
    get restaurant_path(restaurants(:bistrot)), headers: { "Accept-Language" => "en" }
    assert_select "#statistics", text: /67% speculoos-free.*3 approved visits/m
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "un restaurant inconnu donne une 404" do
    get restaurant_path(id: 0)
    assert_response :not_found
  end

  test "la liste mène à la fiche" do
    get root_path
    assert_select "#restaurants-list a[href=?]", restaurant_path(restaurants(:bistrot))
  end

  test "un restaurant ne peut être ni modifié ni supprimé par le web" do
    sign_in_as users(:alice)
    get "/restaurants/#{restaurants(:bistrot).id}/edit"
    assert_response :not_found

    patch "/restaurants/#{restaurants(:bistrot).id}", params: { restaurant: { name: "Piraté" } }
    assert_response :not_found

    assert_no_difference -> { Restaurant.count } do
      delete "/restaurants/#{restaurants(:bistrot).id}"
    end
    assert_response :not_found
    assert_equal "Bistrot Mixte", restaurants(:bistrot).reload.name
  end

  test "ajout limité à 10 par heure et par personne" do
    with_rate_limit_store do
      sign_in_as users(:alice)
      assert_difference -> { Restaurant.count }, 10 do
        11.times { post restaurants_path, params: { restaurant: restaurant_params } }
      end
      assert_response :too_many_requests
      delete sign_out_path

      sign_in_as users(:bob)
      assert_difference -> { Restaurant.count } do
        post restaurants_path, params: { restaurant: restaurant_params }
      end
    end
  end

  private

  def assert_not_listed(restaurant)
    get root_path
    assert_select "#restaurant_#{restaurant.id}", count: 0
    assert_no_match restaurant.name, response.body
    get restaurants_path(format: :json)
    assert_not_includes response.parsed_body.pluck("id"), restaurant.id
  end

  def restaurant_params
    { name: "Café des Arts", address: "6 rue des Arts, 31000 Toulouse", latitude: "43.6045", longitude: "1.4440" }
  end
end
