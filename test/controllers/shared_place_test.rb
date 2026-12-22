require "test_helper"

# Un lieu de Google déjà proposé par un autre compte, en attente : la visite s'y rattache au
# lieu d'en faire un second restaurant. Le restaurant reste invisible (recherche, listes, carte,
# fiche) et son auteur n'est jamais dit ; seul le lieu choisi chez Google y mène.
class SharedPlaceTest < ActionDispatch::IntegrationTest
  PLACE_ID = "ChIJ_Lieu-de-test_0123".freeze

  setup do
    require_vips
    @emile = member("love", "emile")
  end

  test "scénario d'une tablée : trois comptes ajoutent le même lieu l'un après l'autre, un seul restaurant, trois visites en attente" do
    authors = [ users(:alice), users(:bob), @emile ]
    assert_difference -> { Restaurant.count }, 1 do
      assert_difference -> { Visit.count }, 3 do
        authors.each_with_index do |user, n|
          sign_in_as user
          # Chacun cherche d'abord le lieu : connu dès le deuxième.
          post restaurant_place_path, params: { google_place_id: PLACE_ID, latitude: "43.6045", longitude: "1.4440" }
          assert_response(n.zero? ? :not_found : :success)
          post visits_path, params: new_params(name: "Chez Léa #{n}") # le nom proposé peut changer
          assert_response :see_other
          notice = n.zero? ? "Visite enregistrée, en attente de modération" : "Ce restaurant était déjà dans l'app : ta visite y est ajoutée, en attente de modération."
          assert_equal notice, flash[:notice]
          delete sign_out_path
        end
      end
    end

    restaurant = Restaurant.find_by!(google_place_id: PLACE_ID)
    assert_equal [ users(:alice), "Chez Léa 0", :pending ], [ restaurant.user, restaurant.name, restaurant.status ]
    visits = restaurant.visits.order(:id)
    assert_equal authors, visits.map(&:user)
    assert visits.all? { |visit| visit.status == :pending }
    assert_equal [ true, false, false ], visits.map(&:with_new_restaurant?)

    # La file des visites les montre ensemble, le restaurant avec la visite qui l'a proposé.
    sign_in_as users(:diane)
    counted_visit(users(:bob), restaurants(:nouveau), moderated: false, created_at: 1.minute.from_now)
    get admin_visits_path
    ids = css_select("#moderation-queue article[id^=moderation_visit_]").pluck("id")
    group = visits.map { |visit| "moderation_visit_#{visit.id}" }
    assert_equal group, ids.select { |id| group.include?(id) }
    assert_equal ids.index(group.first) + 1, ids.index(group.second)
    assert_equal ids.index(group.first) + 2, ids.index(group.third)
    assert_select "section#new_restaurant_#{restaurant.id}", 1
    assert_select "#pending_visits_restaurant_#{restaurant.id} li", 3
    assert_select "article#moderation_visit_#{visits.second.id} .joined-restaurant", /Restaurant en attente, proposé avec une autre visite/

    # Valider la visite qui l'a proposé valide le restaurant ; les autres restent à relire.
    patch approve_admin_visit_path(visits.first), params: { version: visits.first.review_version, restaurant_version: restaurant.review_version }
    assert_equal "Visite et restaurant approuvés.", flash[:notice]
    assert_equal [ :approved, :approved, :pending, :pending ], [ restaurant, *visits ].map { |record| record.reload.status }
    get admin_visits_path
    assert_select "article#moderation_visit_#{visits.second.id} .restaurant-address", /Toulouse/
    assert_select "article#moderation_visit_#{visits.second.id} .joined-restaurant", count: 0
  end

  test "le restaurant rattaché reste invisible : ni recherche, ni liste, ni carte, ni fiche, ni auteur" do
    restaurant = pending_place
    sign_in_as users(:bob)
    post restaurant_place_path, params: { google_place_id: PLACE_ID, latitude: "43.6045", longitude: "1.4440" }
    assert_response :success
    assert_equal({ "url" => new_restaurant_visit_path(restaurant) }, response.parsed_body, "ni nom ni adresse avant validation")
    assert_no_match(/alice/, response.body)

    get new_restaurant_visit_path(restaurant)
    assert_response :success
    assert_select "#pending-restaurant", "Ce restaurant attend sa validation : ta visite sera relue avec lui."
    assert_unread_name
    assert_select "a[href=?]", restaurant_path(restaurant), count: 0
    assert_no_match(/alice/, response.body)

    get new_visit_path(q: "Pas Encore")
    assert_select "#restaurant-results a[href=?]", new_restaurant_visit_path(restaurant), count: 0
    get restaurants_path(q: "Pas Encore")
    assert_no_match(/Le Pas Encore/, response.body)
    get restaurants_path(format: :json, south: 43, west: 1, north: 44, east: 2)
    assert_not_includes response.parsed_body["restaurants"].pluck("id"), restaurant.id
    post nearby_restaurants_path, params: { latitude: "43.604", longitude: "1.444", accuracy: "10" }
    assert_empty response.parsed_body["restaurants"]
    get restaurant_path(restaurant)
    assert_response :not_found

    # Sa visite, enregistrée là, ne montre pas de lien vers la fiche.
    assert_difference -> { restaurant.visits.count } do
      post restaurant_visits_path(restaurant), params: { visit: rated.merge(new_photos: [ upload ]) }
    end
    visit = restaurant.visits.order(:id).last
    assert_equal [ users(:bob), :pending ], [ visit.user, visit.status ]
    get visit_path(visit)
    assert_response :success
    assert_select "a[href=?]", restaurant_path(restaurant), count: 0
    assert_no_match(/alice/, response.body)
    [ visit_path(visit), edit_visit_path(visit), visits_path ].each do |path|
      get path
      assert_unread_name
    end

    # Refusé, son nom reste caché ; publié, il s'affiche.
    restaurant.reject!
    get visit_path(visit)
    assert_unread_name("Restaurant non publié")
    restaurant.approve!
    get visit_path(visit)
    assert_select "h1", "Le Pas Encore"
  end

  test "l'auteur du restaurant et les admins voient son nom avant validation" do
    restaurant = pending_place
    [ users(:alice), users(:diane) ].each do |user|
      sign_in_as user
      post restaurant_place_path, params: { google_place_id: PLACE_ID, latitude: "43.6045", longitude: "1.4440" }
      assert_equal({ "name" => "Le Pas Encore", "address" => restaurant.address, "url" => new_restaurant_visit_path(restaurant) }, response.parsed_body)
      get new_restaurant_visit_path(restaurant)
      assert_select "h1 + p", "Le Pas Encore"
      delete sign_out_path
    end
  end

  test "sans le lieu choisi chez Google, le restaurant en attente d'un autre reste introuvable" do
    restaurant = pending_place
    sign_in_as users(:bob)
    get new_restaurant_visit_path(restaurant)
    assert_response :not_found
    post restaurant_visits_path(restaurant), params: { visit: rated.merge(new_photos: [ upload ]) }
    assert_response :not_found

    # Le lieu choisi ailleurs (plus de 150 m), ou un autre lieu : toujours rien.
    post restaurant_place_path, params: { google_place_id: PLACE_ID, latitude: "43.6060", longitude: "1.4440" }
    assert_response :not_found
    post restaurant_place_path, params: { google_place_id: "ChIJ_autre", latitude: "43.6045", longitude: "1.4440" }
    assert_response :not_found
    get new_restaurant_visit_path(restaurant)
    assert_response :not_found

    # Ce qu'un compte a choisi ne vaut pas pour un autre, ni après sa déconnexion.
    post restaurant_place_path, params: { google_place_id: PLACE_ID, latitude: "43.6045", longitude: "1.4440" }
    get new_restaurant_visit_path(restaurant)
    assert_response :success
    delete sign_out_path
    get new_restaurant_visit_path(restaurant)
    assert_response :not_found
    sign_in_as @emile
    get new_restaurant_visit_path(restaurant)
    assert_response :not_found
  end

  test "refusé ou validé entre-temps : plus de rattachement en attente" do
    restaurant = pending_place
    sign_in_as users(:bob)
    post restaurant_place_path, params: { google_place_id: PLACE_ID, latitude: "43.6045", longitude: "1.4440" }
    restaurant.reject!
    get new_restaurant_visit_path(restaurant)
    assert_response :not_found
    post restaurant_place_path, params: { google_place_id: PLACE_ID, latitude: "43.6045", longitude: "1.4440" }
    assert_response :not_found
    # Son lieu est libéré : un nouveau restaurant, avec l'identifiant.
    assert_difference -> { Restaurant.count } do
      post visits_path, params: new_params
    end
    assert_equal PLACE_ID, Restaurant.order(:id).last.google_place_id
  end

  test "le lieu d'un autre compte en attente, mais loin de la position reçue : un restaurant à part, sans l'identifiant" do
    restaurant = pending_place
    sign_in_as users(:bob)
    assert_difference [ "Restaurant.count", "Visit.count" ], 1 do
      post visits_path, params: new_params(latitude: "43.6060") # à 170 m environ
    end
    created = Restaurant.order(:id).last
    assert_equal [ users(:bob), nil ], [ created.user, created.google_place_id ]
    assert_equal PLACE_ID, restaurant.reload.google_place_id
    assert_empty restaurant.visits
  end

  test "rattachée, la visite ne prend qu'une place dans la file, et le compte garde sa limite d'une par jour" do
    restaurant = pending_place
    8.times { |n| Restaurant.create!(name: "Autre #{n}", address: "Ici", latitude: n, longitude: 1, user: users(:bob)) }
    sign_in_as users(:bob)
    assert_difference -> { restaurant.visits.count } do
      post visits_path, params: new_params
    end
    post visits_path, params: new_params
    assert_response :unprocessable_entity
    assert_equal 1, restaurant.visits.where(user: users(:bob)).count
  end

  test "sans compte, jamais de rattachement à un restaurant en attente" do
    restaurant = pending_place
    post restaurant_place_path, params: { google_place_id: PLACE_ID, latitude: "43.6045", longitude: "1.4440" }
    assert_response :unauthorized
    get new_restaurant_visit_path(restaurant)
    assert_response :not_found
  end

  private

  def assert_unread_name(label = "Restaurant en attente de validation")
    assert_response :success
    assert_includes response.body, label
    assert_no_match(/Le Pas Encore|rue des Arts/, response.body)
  end

  # Le restaurant en attente d'Alice, avec son lieu Google, à 55 m de la position envoyée.
  def pending_place
    restaurants(:en_attente).tap { |restaurant| restaurant.update!(google_place_id: PLACE_ID) }
  end

  def restaurant_params(**attributes)
    { name: "Chez Léa", address: "6 rue des Arts, 31000 Toulouse, France", latitude: "43.6045", longitude: "1.4440", google_place_id: PLACE_ID }.merge(attributes)
  end

  def new_params(**restaurant)
    { restaurant: restaurant_params(**restaurant), visit: rated(comment: "Un carré de chocolat").merge(new_photos: [ upload ]) }
  end
end
