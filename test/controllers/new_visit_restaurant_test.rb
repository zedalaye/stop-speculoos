require "test_helper"

# Nouvelle visite sans restaurant choisi : on le cherche dans l'app, sinon on l'ajoute (Google,
# après un clic) et il s'enregistre avec la visite, ou rien ne l'est.
class NewVisitRestaurantTest < ActionDispatch::IntegrationTest
  PLACE_ID = "ChIJ_Lieu-de-test_0123".freeze

  setup { @alice = users(:alice) }

  # Recherche

  test "sans connexion, la recherche sans compte, jamais d'ajout de restaurant ; sans équipe, l'équipe d'abord, puis retour ici" do
    get new_visit_path
    assert_response :success
    assert_select "#guest-find"
    assert_no_difference -> { Restaurant.count } do
      post visits_path, params: { restaurant: restaurant_params, visit: rated }
    end
    assert_redirected_to sign_in_path

    @alice.update_columns(team: nil, team_chosen_at: nil)
    sign_in_as @alice
    get new_visit_path(q: "café")
    assert_redirected_to account_path
    patch team_path, params: { user: { team: "love" } }
    assert_redirected_to new_visit_path
  end

  test "d'abord « Quel restaurant ? », sans formulaire de visite ni Google avant une recherche" do
    sign_in_as @alice
    get new_visit_path
    assert_response :success
    assert_select "h1", "Ajouter une visite"
    assert_select "h2", "Quel restaurant\u00a0?"
    assert_select "form[role=search][method=get][action=?] input[type=search][name=q][aria-describedby=find-help]", new_visit_path
    assert_select "label[for=q]", "Nom ou ville"
    assert_select "#restaurant-results, #no-results, #new-restaurant", count: 0
    assert_select "form[action=?]", visits_path, count: 0
  end

  test "résultats : nom, adresse, état pour les siens, et un lien qui garde le restaurant choisi" do
    sign_in_as @alice
    get new_visit_path(q: "Bordeaux")
    assert_select "#restaurant-results li", 2
    assert_select "#result_restaurant_#{restaurants(:nouveau).id}", text: /Le Nouveau.*4 quai des Chartrons, 33000 Bordeaux/m
    assert_select "#result_restaurant_#{restaurants(:nouveau).id} a.btn[href=?][aria-label=?]", new_restaurant_visit_path(restaurants(:nouveau)), "Choisir Le Nouveau", "Choisir"
    assert_select "input[name=q][value=?]", "Bordeaux"

    get new_visit_path(q: "toulouse")
    assert_select "#result_restaurant_#{restaurants(:en_attente).id}", /En attente de modération/
    delete sign_out_path

    sign_in_as users(:bob)
    get new_visit_path(q: "toulouse")
    assert_select "#restaurant-results", count: 0
    assert_select "#no-results", "Aucun restaurant trouvé pour «\u00a0toulouse\u00a0»."
    assert_select "#new-restaurant h2", "Pas dans la liste\u00a0?"
  end

  test "pages de résultats, avec la recherche dans les liens" do
    12.times { |n| Restaurant.create!(name: "Kermesse #{n}", address: "#{n} rue, 44000 Nantes", latitude: 47, longitude: -1.5, moderated: true) }
    sign_in_as @alice
    get new_visit_path(q: "kermesse")
    assert_select "#restaurant-results li", 10
    assert_select "nav a[rel=next][href=?]", new_visit_path(q: "kermesse", page: 2)
    assert_select "a[rel=prev]", count: 0

    get new_visit_path(q: "kermesse", page: 2)
    assert_select "#restaurant-results li", 2
    assert_select "nav a[rel=prev][href=?]", new_visit_path(q: "kermesse", page: 1)
    assert_select "a[rel=next]", count: 0
  end

  test "une page de résultats ne fait pas une requête par restaurant" do
    sign_in_as @alice
    get new_visit_path(q: "kermesse")
    few = count_queries { get new_visit_path(q: "kermesse") }
    9.times { |n| Restaurant.create!(name: "Kermesse #{n}", address: "#{n} rue", latitude: 47, longitude: -1.5, moderated: true) }
    assert_equal few, count_queries { get new_visit_path(q: "kermesse") }
  end

  test "en anglais" do
    sign_in_as @alice
    get new_visit_path(q: "zzz"), headers: { "Accept-Language" => "en" }
    assert_select "h2", "Which restaurant?"
    assert_select "#no-results", "No restaurant found for “zzz”."
    assert_select "#new-restaurant h2", "Not in the list?"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "l'ancien parcours, depuis la fiche, garde le restaurant choisi, sans recherche ni Google" do
    sign_in_as @alice
    restaurant = restaurants(:nouveau)
    get restaurant_path(restaurant)
    assert_select "a.btn[href=?]", new_restaurant_visit_path(restaurant), "Ajouter une visite"
    get new_restaurant_visit_path(restaurant)
    assert_select "main p", restaurant.name
    assert_select "main form[action=?]", restaurant_visits_path(restaurant)
    assert_select "form[role=search], [name^='restaurant['], [data-controller~=places-autocomplete]", count: 0
  end

  # Restaurant nouveau, avec la visite

  test "formulaire : l'adresse et la suite n'apparaissent qu'avec un lieu choisi, champs du restaurant à part" do
    sign_in_as @alice
    get new_visit_path(q: "zzz")
    assert_select "#new-restaurant form[action=?][data-controller~=places-autocomplete][data-places-autocomplete-lookup-value=?]", visits_path, restaurant_place_path
    assert_select "#visit-details[hidden] input[type=text][name='restaurant[name]']"
    %w[latitude longitude google_place_id].each { |field| assert_select "#visit-details input[type=hidden][name='restaurant[#{field}]']" }
    assert_select "#visit-details[hidden] input[type=file][name='visit[new_photos][]']"
    assert_select "#known-restaurant[hidden] a[data-places-autocomplete-target=knownLink]", "Ajouter ma visite à ce restaurant"
    assert_select "[name='restaurant[region]'], [name='restaurant[moderated]']", count: 0
  end

  test "le restaurant et la visite s'enregistrent ensemble, en attente, au nom du compte" do
    sign_in_as @alice
    assert_difference [ "Restaurant.count", "Visit.count" ], 1 do
      post visits_path, params: new_params
    end
    visit = Visit.order(:id).last
    restaurant = visit.restaurant
    assert_redirected_to visit_path(visit)
    assert_equal "Visite enregistrée, en attente de modération", flash[:notice]
    assert_equal [ :pending, :pending ], [ visit.status, restaurant.status ]
    assert_equal [ @alice, @alice ], [ visit.user, restaurant.user ]
    assert_equal [ "Chez Léa", "6 rue des Arts, 31000 Toulouse, France", PLACE_ID, "occitanie" ],
      restaurant.values_at(:name, :address, :google_place_id, :region)
    assert_equal [ 43.6045, 1.444 ], [ restaurant.latitude.to_f, restaurant.longitude.to_f ]
    assert_equal 1, visit.photos.count
  end

  test "ni l'état, ni l'auteur, ni la région ne viennent du navigateur" do
    sign_in_as @alice
    post visits_path, params: new_params(moderated: true, user_id: users(:bob).id, rejected_at: Time.current, region: "corse")
    restaurant = Restaurant.order(:id).last
    assert_equal [ :pending, @alice, "occitanie" ], [ restaurant.status, restaurant.user, restaurant.region ]
  end

  test "sans code postal français, la région est inconnue" do
    sign_in_as @alice
    post visits_path, params: new_params(address: "Hauptstraße 1, 10115 Berlin, Deutschland")
    assert_nil Restaurant.order(:id).last.region
  end

  test "position et lieu de Google contrôlés : rien n'est enregistré, la saisie reste" do
    sign_in_as @alice
    [ { latitude: "" }, { latitude: "91" }, { longitude: "-181" }, { latitude: "abc" }, { google_place_id: "<script>" },
      { google_place_id: "a" * 256 }, { google_place_id: "ChIJ x" }, { name: "" } ].each do |invalid|
      assert_no_difference [ "Restaurant.count", "Visit.count", "ActiveStorage::Blob.count" ] do
        post visits_path, params: new_params(**invalid)
      end
      assert_response :unprocessable_entity, invalid.inspect
      assert_select "[role=alert] li"
      assert_select "#visit-details:not([hidden]) textarea[name='visit[comment]']", "Un carré de chocolat"
      assert_select "input[name='restaurant[address]'][value=?]", "6 rue des Arts, 31000 Toulouse, France"
    end
  end

  test "une visite refusée ne laisse pas de restaurant, et inversement" do
    sign_in_as @alice
    assert_no_difference [ "Restaurant.count", "Visit.count", "ActiveStorage::Blob.count" ] do
      post visits_path, params: new_params.deep_merge(visit: { accompaniment: "" })
      assert_response :unprocessable_entity
      assert_select "[role=alert] li", "Choisis ce qui accompagnait ta boisson."
      post visits_path, params: new_params.deep_merge(visit: { new_photos: [] })
      assert_response :unprocessable_entity
    end
  end

  test "tout ou rien : la visite non enregistrée défait le restaurant et supprime ses photos" do
    sign_in_as @alice
    blobs = ActiveStorage::Blob.count
    with_method(Visit, :save, -> { false }) do
      assert_no_difference [ "Restaurant.count", "Visit.count" ] do
        perform_enqueued_jobs(only: [ PurgePhotoJob, ActiveStorage::PurgeJob ]) { post visits_path, params: new_params }
      end
    end
    assert_response :unprocessable_entity
    assert_equal blobs, ActiveStorage::Blob.count

    with_method(Visit, :save, -> { raise ActiveRecord::StatementInvalid, "panne" }) do
      assert_no_difference [ "Restaurant.count", "Visit.count" ] do
        perform_enqueued_jobs(only: [ PurgePhotoJob, ActiveStorage::PurgeJob ]) do
          assert_raises(ActiveRecord::StatementInvalid) { post visits_path, params: new_params }
        end
      end
    end
    assert_equal blobs, ActiveStorage::Blob.count
    assert_nil Restaurant.find_by(google_place_id: PLACE_ID)
  end

  test "un lieu de Google déjà publié, à la position reçue, reçoit la visite, sans doublon" do
    known = restaurants(:petit_cafe)
    known.update!(google_place_id: PLACE_ID, latitude: 43.6050, longitude: 1.4447) # à 75 m environ
    sign_in_as users(:bob)
    assert_no_difference -> { Restaurant.count } do
      assert_difference -> { known.visits.count } do
        post visits_path, params: new_params(name: "Autre nom")
      end
    end
    assert_redirected_to visit_path(known.visits.order(:id).last)
    assert_equal "Ce restaurant était déjà dans l'app : ta visite y est ajoutée, en attente de modération.", flash[:notice]
    assert_equal "Le Petit Café", known.reload.name
  end

  test "un lieu déjà en attente pour le même compte reçoit la visite ; elle ne prend qu'une place" do
    pending = restaurants(:en_attente) # d'Alice
    pending.update!(google_place_id: PLACE_ID)
    8.times { Restaurant.create!(restaurant_params(google_place_id: nil).merge(user: @alice)) } # 9 en attente avec en_attente
    sign_in_as @alice
    assert_difference -> { pending.visits.count } do
      post visits_path, params: new_params
    end
  end

  test "un lieu publié loin de la position reçue : un restaurant à part, sans l'identifiant" do
    known = restaurants(:petit_cafe)
    sign_in_as users(:bob)
    [ [ 45.767, 4.834 ], [ 43.6060, 1.4440 ] ].each do |latitude, longitude| # Lyon, puis à 170 m
      known.update!(google_place_id: PLACE_ID, latitude: latitude, longitude: longitude)
      assert_no_difference -> { known.visits.count } do
        assert_difference [ "Restaurant.count", "Visit.count" ], 1 do
          post visits_path, params: new_params
        end
      end
      created = Restaurant.order(:id).last
      assert_equal [ users(:bob), nil, false ], [ created.user, created.google_place_id, created.moderated? ]
      assert_equal "Visite enregistrée, en attente de modération", flash[:notice]
      assert_equal PLACE_ID, known.reload.google_place_id
    end
  end

  test "le lieu d'un autre compte en attente reçoit la visite, sans doublon ni rien dire de son auteur" do
    hidden = restaurants(:en_attente) # d'Alice, en attente, à 55 m
    hidden.update!(google_place_id: PLACE_ID)
    sign_in_as users(:bob)
    assert_no_difference -> { Restaurant.count } do
      assert_difference -> { hidden.visits.count } do
        post visits_path, params: new_params
      end
    end
    assert_equal "Ce restaurant était déjà dans l'app : ta visite y est ajoutée, en attente de modération.", flash[:notice]
    assert_equal [ users(:alice), PLACE_ID, :pending ], [ hidden.reload.user, hidden.google_place_id, hidden.status ]
  end

  test "un restaurant refusé libère son lieu : le même lieu s'ajoute à nouveau, avec son identifiant" do
    rejected = restaurants(:en_attente)
    rejected.update!(google_place_id: PLACE_ID)
    rejected.reject!
    assert_nil rejected.reload.google_place_id

    sign_in_as users(:bob)
    assert_difference [ "Restaurant.count", "Visit.count" ], 1 do
      post visits_path, params: new_params
    end
    created = Restaurant.order(:id).last
    assert_equal [ users(:bob), PLACE_ID ], [ created.user, created.google_place_id ]
    assert_equal "Visite enregistrée, en attente de modération", flash[:notice]
  end

  test "le même lieu ajouté au même instant par un autre compte : gardé sans l'identifiant" do
    Restaurant.create!(restaurant_params.merge(user: users(:bob))) # en attente, chez Bob
    sign_in_as @alice
    with_method(Restaurant.singleton_class, :find_by, ->(*) { nil }) do # pas encore vu par adopt_known_place
      assert_difference [ "Restaurant.count", "Visit.count" ], 1 do
        post visits_path, params: new_params
      end
    end
    assert_nil Restaurant.order(:id).last.google_place_id
  end

  test "deux places dans la file : refusé à neuf contenus en attente, avec la saisie" do
    8.times { Restaurant.create!(restaurant_params(google_place_id: nil).merge(user: @alice)) } # 9 avec en_attente
    sign_in_as @alice
    assert_no_difference [ "Restaurant.count", "Visit.count", "ActiveStorage::Blob.count" ] do
      post visits_path, params: new_params
    end
    assert_response :unprocessable_entity
    assert_select "[role=alert] li", /10 visites et restaurants en attente/
    assert_select "input[name='restaurant[name]'][value=?]", "Chez Léa"

    assert_difference -> { Visit.count } do
      post restaurant_visits_path(restaurants(:nouveau)), params: { visit: rated.merge(new_photos: [ upload ]) }
    end
  end

  test "limites : 10 visites et 10 restaurants par heure et par compte" do
    with_rate_limit_store do
      sign_in_as @alice
      ApplicationController.cache_store.increment("rate-limit:visits:restaurant:#{@alice.id}", 10, expires_in: 1.hour)
      assert_no_difference [ "Restaurant.count", "Visit.count" ] do
        post visits_path, params: new_params
      end
      assert_response :too_many_requests
      assert_select "[role=alert]", /trop de restaurants/
      assert_select "input[name='restaurant[name]'][value=?]", "Chez Léa"

      # Aucune recherche avec la réponse, même si l'adresse demandée en contient une.
      searches = 0
      original = Restaurant.method(:matching)
      Restaurant.define_singleton_method(:matching) { |query, *rest| searches += 1 if query.present?; original.call(query, *rest) }
      begin
        post visits_path(q: "bordeaux"), params: new_params
      ensure
        Restaurant.singleton_class.remove_method(:matching)
        Restaurant.define_singleton_method(:matching, original)
      end
      assert_response :too_many_requests
      assert_equal 0, searches

      # Une visite d'un restaurant déjà là reste possible.
      assert_difference -> { Visit.count } do
        post restaurant_visits_path(restaurants(:nouveau)), params: { visit: rated.merge(new_photos: [ upload ]) }
      end

      ApplicationController.cache_store.increment("rate-limit:visits:#{@alice.id}", 10, expires_in: 1.hour)
      post visits_path, params: new_params
      assert_response :too_many_requests
      assert_select "[role=alert]", /trop de visites/
    end
  end

  # Restaurant d'un lieu de Google, pour le formulaire

  test "lieu de Google déjà dans l'app : seulement ceux que le compte peut choisir, sinon 404" do
    post restaurant_place_path, params: { google_place_id: PLACE_ID }
    assert_response :unauthorized
    assert_empty response.body

    known = restaurants(:petit_cafe)
    known.update!(google_place_id: PLACE_ID)
    pending = restaurants(:en_attente)
    pending.update!(google_place_id: "ChIJ_en_attente")

    sign_in_as users(:bob)
    post restaurant_place_path, params: { google_place_id: PLACE_ID, latitude: "45.7672", longitude: "4.8345" }
    assert_response :success
    assert_equal({ "name" => "Le Petit Café", "address" => known.address, "url" => new_restaurant_visit_path(known) }, response.parsed_body)
    # Jamais dans une adresse : plus de GET (l'adresse est celle d'une fiche, introuvable).
    get "/restaurants/place", params: { google_place_id: PLACE_ID, latitude: "45.7672", longitude: "4.8345" }
    assert_response :not_found

    # En attente chez Alice : Bob, qui a choisi ce lieu, peut s'y rattacher (SharedPlaceTest).
    post restaurant_place_path, params: { google_place_id: "ChIJ_en_attente", latitude: "43.604", longitude: "1.444" }
    assert_equal({ "url" => new_restaurant_visit_path(pending) }, response.parsed_body)
    [ "", "inconnu" ].each do |id|
      post restaurant_place_path, params: { google_place_id: id, latitude: "43.604", longitude: "1.444" }
      assert_response :not_found, id
    end
    post restaurant_place_path
    assert_response :not_found
    post restaurant_place_path, params: { google_place_id: { a: 1 } }
    assert_response :not_found
    # Ailleurs, ou sans position : 404.
    [ { latitude: "45.769", longitude: "4.834" }, { latitude: "48.8", longitude: "2.3" }, {}, { latitude: "45.767" },
      { latitude: "abc", longitude: "4.834" }, { latitude: [ "45.767" ], longitude: "4.834" } ].each do |position|
      post restaurant_place_path, params: { google_place_id: PLACE_ID, **position }
      assert_response :not_found, position.inspect
    end
    delete sign_out_path

    sign_in_as @alice
    post restaurant_place_path, params: { google_place_id: "ChIJ_en_attente", latitude: "43.604", longitude: "1.444" }
    assert_response :success
    pending.reject!
    post restaurant_place_path, params: { google_place_id: "ChIJ_en_attente", latitude: "43.604", longitude: "1.444" }
    assert_response :not_found
  end

  test "lieu de Google : 60 demandes par 10 minutes et par compte" do
    with_rate_limit_store(step: 6) do
      sign_in_as @alice
      10.times { post restaurant_place_path, params: { google_place_id: PLACE_ID } }
      assert_response :not_found
      post restaurant_place_path, params: { google_place_id: PLACE_ID }
      assert_response :too_many_requests
    end
  end

  test "recherche : 60 par 10 minutes et par compte, puis la page sans résultats" do
    with_rate_limit_store do
      sign_in_as @alice
      get new_visit_path(q: "bordeaux")
      assert_response :success
      ApplicationController.cache_store.increment("rate-limit:visits:search:#{@alice.id}", 59, expires_in: 10.minutes)
      get new_visit_path(q: "bordeaux", page: 2)
      assert_response :too_many_requests
      assert_select "[role=alert]", /trop de recherches/
      assert_select "form[role=search]"
      assert_select "#restaurant-results, #no-results, #new-restaurant", count: 0

      # Sans recherche, la page et le formulaire d'un restaurant choisi restent là.
      get new_visit_path
      assert_response :success
      get new_restaurant_visit_path(restaurants(:nouveau))
      assert_response :success
      delete sign_out_path

      sign_in_as users(:bob)
      get new_visit_path(q: "bordeaux")
      assert_response :success
    end
  end

  private

  def restaurant_params(**attributes)
    { name: "Chez Léa", address: "6 rue des Arts, 31000 Toulouse, France", latitude: "43.6045", longitude: "1.4440", google_place_id: PLACE_ID }.merge(attributes)
  end

  # Avec sa photo, obligatoire.
  def new_params(**restaurant)
    require_vips
    { restaurant: restaurant_params(**restaurant), visit: rated(comment: "Un carré de chocolat").merge(new_photos: [ upload ]) }
  end

  def count_queries(&block)
    count = 0
    record = ->(*, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record", &block)
    count
  end
end
