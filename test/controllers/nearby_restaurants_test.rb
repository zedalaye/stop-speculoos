require "test_helper"

# « Je suis au restaurant » : les restaurants de l'app autour d'une position reçue en POST,
# jamais enregistrée ni journalisée.
class NearbyRestaurantsTest < ActionDispatch::IntegrationTest
  # Place Bellecour, Lyon. Un degré de latitude fait environ 111 195 m.
  HERE = { latitude: 45.7578, longitude: 4.832 }.freeze
  METERS = NearbyRestaurants::METERS_PER_DEGREE

  setup { @alice = users(:alice) }

  test "sans connexion, vers la connexion ; en GET, aucune route" do
    post nearby_restaurants_path, params: position
    assert_redirected_to sign_in_path
    sign_in_as @alice
    get "/restaurants/nearby", params: position
    assert_response :not_found
  end

  test "à moins de 250 m, du plus proche au plus loin, 10 au plus, distance arrondie" do
    far = place("Trop loin", north: 260)
    near = place("Tout près", north: 3)
    middle = place("Au milieu", north: 0, east: 120)
    edge = place("Au bord", north: -243)
    sign_in_as @alice

    post nearby_restaurants_path, params: position(accuracy: "20"), as: :json
    assert_response :success
    restaurants = response.parsed_body["restaurants"]
    assert_equal [ "Tout près", "Au milieu", "Au bord" ], restaurants.pluck("name")
    assert_equal [ "à moins de 10 m", "à 120 m", "à 240 m" ], restaurants.pluck("distance")
    assert_equal({ "name" => "Tout près", "address" => near.address, "distance" => "à moins de 10 m", "pending" => false,
                   "url" => new_restaurant_visit_path(near) }, restaurants.first)
    assert_not_includes restaurants.pluck("name"), far.name
    assert_equal [ middle, edge ].map { |restaurant| new_restaurant_visit_path(restaurant) }, restaurants.drop(1).pluck("url")

    12.times { |n| place("Kermesse #{n}", north: 50 + n) }
    post nearby_restaurants_path, params: position
    assert_equal 10, response.parsed_body["restaurants"].size
    assert_equal "Tout près", response.parsed_body["restaurants"].first["name"]
  end

  test "en anglais" do
    place("Near", north: 42)
    sign_in_as @alice
    post nearby_restaurants_path, params: position, headers: { "Accept-Language" => "en" }
    assert_equal [ "40 m away" ], response.parsed_body["restaurants"].pluck("distance")
  end

  test "comme la recherche : publiés et ses propres restaurants en attente, jamais ceux d'un autre ni les refusés" do
    published = place("Publié", north: 10)
    mine = place("Le mien", north: 20, moderated: false, user: @alice)
    place("Celui de Bob", north: 30, moderated: false, user: users(:bob))
    place("Refusé", north: 40, moderated: false, user: @alice, rejected_at: Time.current)
    place("Refusé validé", north: 50, moderated: false, rejected_at: Time.current)

    sign_in_as @alice
    post nearby_restaurants_path, params: position
    assert_equal [ [ "Publié", false ], [ "Le mien", true ] ], response.parsed_body["restaurants"].map { |r| r.values_at("name", "pending") }
    delete sign_out_path

    sign_in_as users(:diane) # admin : pas plus que les autres
    post nearby_restaurants_path, params: position
    assert_equal [ published.name ], response.parsed_body["restaurants"].pluck("name")
    assert_not_includes response.body, mine.name
  end

  test "rien autour : une liste vide" do
    sign_in_as @alice
    post nearby_restaurants_path, params: { latitude: "-45.5", longitude: "170.25" }
    assert_response :success
    assert_equal({ "restaurants" => [] }, response.parsed_body)
  end

  test "bornes : nombres décimaux sur le globe, sinon 400 sans corps" do
    sign_in_as @alice
    [ {}, { latitude: "45.7" }, { latitude: "abc", longitude: "4.8" }, { latitude: "91", longitude: "4.8" }, { latitude: "45", longitude: "-180.5" },
      { latitude: "1e2", longitude: "4" }, { latitude: "45,7", longitude: "4.8" }, { latitude: " 45.7", longitude: "4.8" },
      { latitude: "45.12345678901", longitude: "4.8" }, { latitude: "1234", longitude: "4" }, { latitude: [ "45.7" ], longitude: "4.8" },
      { latitude: { a: "1" }, longitude: "4.8" }, { latitude: "NaN", longitude: "4" }, { latitude: "45.7", longitude: "4.8", accuracy: "-5" },
      { latitude: "45.7", longitude: "4.8", accuracy: "abc" }, { latitude: "45.7", longitude: "4.8", accuracy: [ "5" ] } ].each do |params|
      post nearby_restaurants_path, params: params
      assert_response :bad_request, params.inspect
      assert_empty response.body
    end
    [ { latitude: "90", longitude: "180" }, { latitude: "-90", longitude: "-180" }, { latitude: "-0.5", longitude: "0" },
      { latitude: "45.7", longitude: "4.8", accuracy: "" }, { latitude: "45.7", longitude: "4.8", accuracy: "12.5" } ].each do |params|
      post nearby_restaurants_path, params: params
      assert_response :success, params.inspect
    end
  end

  test "précision : au-delà de 500 m, 422 sans liste ; sans précision (photo), la liste" do
    place("Tout près", north: 5)
    sign_in_as @alice
    post nearby_restaurants_path, params: position(accuracy: "501")
    assert_response :unprocessable_entity
    assert_empty response.body
    post nearby_restaurants_path, params: position(accuracy: "500")
    assert_response :success
    post nearby_restaurants_path, params: position
    assert_equal [ "Tout près" ], response.parsed_body["restaurants"].pluck("name")
  end

  test "position arrondie à 4 décimales avant tout usage" do
    nearby = NearbyRestaurants.parse(latitude: "45.7578449", longitude: "-4.8320551", accuracy: "8")
    assert_equal [ 45.7578, -4.8321 ], [ nearby.latitude, nearby.longitude ]
    assert_not nearby.imprecise?
  end

  test "une requête bornée, quel que soit le nombre de restaurants autour" do
    sign_in_as @alice
    3.times { |n| place("Avant #{n}", north: n * 10) }
    few = count_queries { post nearby_restaurants_path, params: position }
    20.times { |n| place("Kermesse #{n}", north: 100 + n) }
    assert_equal few, count_queries { post nearby_restaurants_path, params: position }

    sql = []
    callback = ->(*, payload) { sql << payload[:sql] if payload[:sql].include?(%("restaurants")) }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { post nearby_restaurants_path, params: position }
    assert_equal 1, sql.size
    assert_match(/"restaurants"\."latitude" BETWEEN .* AND "restaurants"\."longitude" BETWEEN .*LIMIT/m, sql.first)
  end

  test "20 demandes par 10 minutes et par compte, puis 429 sans corps" do
    with_rate_limit_store do
      sign_in_as @alice
      20.times { post nearby_restaurants_path, params: position }
      assert_response :success
      post nearby_restaurants_path, params: position
      assert_response :too_many_requests
      assert_empty response.body
      delete sign_out_path

      sign_in_as users(:bob)
      post nearby_restaurants_path, params: position
      assert_response :success
    end
  end

  test "la position n'est ni enregistrée, ni dans les journaux, ni dans le cache des limites" do
    sign_in_as @alice
    secret = { latitude: "45.7578123", longitude: "4.8320987", accuracy: "17.25" }
    keys = []
    store = ApplicationController.cache_store
    store.define_singleton_method(:increment) { |key, *args, **options| keys << key; super(key, *args, **options) }
    stored = -> { [ Restaurant.count, Visit.count, Restaurant.maximum(:updated_at), User.maximum(:updated_at) ] }
    before = stored.call
    logs = capture_logs { post nearby_restaurants_path, params: secret }
    assert_equal before, stored.call
    assert_response :success
    assert_includes logs, %(Started POST "/restaurants/nearby")
    assert_match(/"latitude" => "\[FILTERED\]", "longitude" => "\[FILTERED\]", "accuracy" => "\[FILTERED\]"/, logs)
    [ "45.75", "4.83", "17.25" ].each { |value| assert_not_includes logs, value }
    assert_equal [ "rate-limit:restaurants:nearby:#{@alice.id}" ], keys
  ensure
    store.singleton_class.remove_method(:increment)
  end

  # La page « Ajouter une visite »

  test "sans JavaScript, ni bouton ni photo : tout est caché, la recherche par nom reste" do
    sign_in_as @alice
    get new_visit_path
    assert_select "#nearby[hidden][data-nearby-target=panel]" do
      assert_select "button#nearby-locate[hidden][type=button][data-action='nearby#locate'][aria-describedby=nearby-help]", "Je suis au restaurant"
      assert_select "label#nearby-photo[hidden]", /Retrouver le restaurant avec la position d'une photo/
      assert_select "label#nearby-photo input[type=file][data-action='nearby#fromPhoto'][aria-describedby=nearby-photo-help]:not([name])"
      assert_select "#nearby-help", "Ton navigateur te demande ta position. Elle sert sur le moment à trouver les restaurants de l'app à moins de 250 m, et n'est jamais gardée."
      assert_select "#nearby-photo-help", /la photo n'est pas envoyée/
      assert_select "[role=status][data-nearby-target=status]"
    end
    # Le champ de la photo n'appartient à aucun formulaire : le fichier ne part jamais.
    assert_select "form #nearby, form input[data-nearby-target]", count: 0
    assert_select "form[role=search] input[name=q]"
    controller = css_select("[data-controller=nearby]").sole
    assert_equal nearby_restaurants_path, controller["data-nearby-url-value"]
    assert_equal "250", controller["data-nearby-radius-value"]
    messages = JSON.parse(controller["data-nearby-messages-value"])
    assert_equal "Aucun restaurant de l'app à moins de 250 m.", messages["none"]
    assert_match(/refusé/, messages["denied"])
    assert_match(/par son nom/, messages["timeout"])
  end

  test "aussi après une recherche et en anglais ; pas sur le formulaire d'un restaurant déjà choisi" do
    sign_in_as @alice
    get new_visit_path(q: "zzz"), headers: { "Accept-Language" => "en" }
    assert_select "#nearby-locate[hidden]", "I'm at the restaurant"
    assert_select "#nearby-photo", /Find the restaurant from a photo's location/
    assert_equal "No restaurant in the app within 250 m.", JSON.parse(css_select("[data-controller=nearby]").sole["data-nearby-messages-value"])["none"]
    assert_no_match(/translation[ _]missing/i, response.body)

    get new_restaurant_visit_path(restaurants(:nouveau))
    assert_select "#nearby, [data-controller=nearby]", count: 0
  end

  test "données personnelles et règles : la position, utilisée sur le moment, jamais gardée ; Google après un clic" do
    get privacy_path
    assert_select "#position", "Ta position («\u00a0Je suis au restaurant\u00a0», ou celle d'une photo que tu choisis, lue sur ton appareil) sert sur le moment " \
      "à trouver les restaurants proches : arrondie, elle n'est jamais gardée ni écrite dans les journaux. Google ne la reçoit qu'après ton clic sur " \
      "«\u00a0Chercher autour de moi chez Google\u00a0»."
    assert_select "#recipients p", /Google \(ton adresse IP, et ta recherche ou ta position, seulement après ton clic sur «\u00a0Chercher une adresse\u00a0» ou «\u00a0Chercher autour de moi chez Google\u00a0»/
    get privacy_path, headers: { "Accept-Language" => "en" }
    assert_select "#position", /\AYour location .* is never kept or written to the logs\. Google only receives it after you click “Search around me on Google”\.\z/
    get rules_path
    assert_select "#play li", /«\u00a0Je suis au restaurant\u00a0» : ta position sert sur le moment et n'est jamais gardée/
  end

  private

  def position(accuracy: nil)
    { latitude: HERE[:latitude].to_s, longitude: HERE[:longitude].to_s, accuracy: accuracy }.compact
  end

  # Un restaurant à quelques mètres au nord (ou au sud) et à l'est de HERE.
  def place(name, north:, east: 0, moderated: true, user: nil, rejected_at: nil)
    latitude = HERE[:latitude] + north / METERS
    longitude = HERE[:longitude] + east / (METERS * Math.cos(HERE[:latitude] * Math::PI / 180))
    Restaurant.create!(name: name, address: "#{name}, 69002 Lyon, France", latitude: latitude.round(6), longitude: longitude.round(6),
                       moderated: moderated, user: user, rejected_at: rejected_at)
  end

  def count_queries(&block)
    count = 0
    record = ->(*, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record", &block)
    count
  end

  def capture_logs
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io, level: :info)
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end
end
