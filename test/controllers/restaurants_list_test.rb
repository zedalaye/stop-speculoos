require "test_helper"

# La page « Restaurants » : recherche, filtres, pages, et la carte par zone (JSON).
class RestaurantsListTest < ActionDispatch::IntegrationTest
  WORLD = { south: -90, west: -180, north: 90, east: 180 }.freeze

  setup do
    Restaurant.find_each(&:save!) # la région est déduite de l'adresse à l'enregistrement
    @petit_cafe, @brasserie, @bistrot, @nouveau, @pending = restaurants(:petit_cafe, :brasserie, :bistrot, :nouveau, :en_attente)
  end

  test "sans filtre : les restaurants publiés par ordre alphabétique, jamais un restaurant en attente" do
    get restaurants_path
    assert_response :success
    assert_equal [ @bistrot, @brasserie, @nouveau, @petit_cafe ].map { |r| "restaurant_#{r.id}" }, css_select("#restaurants-list > li > div").map { |card| card["id"] }
    assert_no_match @pending.name, response.body
    assert_select "#restaurants-list[aria-label=?]", "Restaurants, page 1"
    assert_select "nav[aria-label=?]", "Pages de la liste", count: 0
  end

  test "recherche par nom ou ville, sans accents ni casse, tous les mots (comme la recherche d'une visite)" do
    assert_listed "CAFE", @petit_cafe
    assert_listed "petit café lyon", @petit_cafe
    assert_listed "bordeaux", @brasserie, @nouveau
    assert_listed "chartrons  BORDEAUX", @nouveau
    assert_listed "café bordeaux"
    assert_listed "toulouse" # en attente : jamais listé
    assert_select "#restaurant-filters input[type=search][name=q][maxlength=?]", Restaurant::SEARCH_MAX_LENGTH.to_s

    @nouveau.update!(name: "L'Œuf à la Coque", address: "9 Rue Émile Zola, 42000 Saint-Étienne, France")
    assert_listed "oeuf", @nouveau
    assert_listed "saint-etienne", @nouveau
    assert_listed "ÉMILE zola", @nouveau
    assert_select "#restaurant-filters input[name=q][value=?]", "ÉMILE zola"
  end

  test "recherche souple : mots collés ou séparés, petite faute, les plus pertinents d'abord" do
    mamma = Restaurant.create!(name: "Mamma Mia", address: "1 rue de la Paix, 69002 Lyon", latitude: 45.76, longitude: 4.83, moderated: true)
    exact = Restaurant.create!(name: "Chez Mamamia", address: "2 rue, 69002 Lyon", latitude: 45.76, longitude: 4.83, moderated: true)
    close = Restaurant.create!(name: "Mamma Mya", address: "3 rue, 69002 Lyon", latitude: 45.76, longitude: 4.83, moderated: true)
    assert_equal [ exact, mamma, close ].map { |r| "restaurant_#{r.id}" }, list_ids(q: "mamamia")
    [ "mama mia", "mammamia", "MAMMA-MIA" ].each { |query| assert_includes list_ids(q: query), "restaurant_#{mamma.id}", query }

    # La carte suit la même recherche.
    get restaurants_path(format: :json, q: "mammamia", **WORLD)
    assert_equal [ "Chez Mamamia", "Mamma Mia", "Mamma Mya" ], response.parsed_body["restaurants"].pluck("name").sort
  end

  test "mêmes limites que la recherche d'une visite : six mots, cent caractères, rien à chercher" do
    assert_listed "petit marche lyon place du 69001 zzz", @petit_cafe # le septième mot est ignoré
    assert_listed "#{'x' * 200}" # tronquée à 100 caractères : rien ne correspond
    [ "a", "%", "_", "' --", "a b c" ].each do |query|
      get restaurants_path(q: query)
      assert_response :success
      assert_select "#no-results", text: /Écris au moins deux lettres/
      assert_select "#restaurants-list", count: 0
    end
    assert_equal list_ids(q: "caf"), list_ids(q: "caf%") # ni % ni _ n'arrivent dans LIKE
  end

  test "filtre de région : une région inconnue est ignorée" do
    get restaurants_path(region: "bretagne")
    assert_select "#no-results", text: /Aucun restaurant ne correspond/
    assert_listed_with({ region: "ile-de-france" }, @bistrot)
    assert_listed_with({ region: "nouvelle-aquitaine" }, @brasserie, @nouveau)
    assert_listed_with({ region: "inconnue" }, @bistrot, @brasserie, @nouveau, @petit_cafe)
    assert_listed_with({ region: [ "bretagne" ] }, @bistrot, @brasserie, @nouveau, @petit_cafe)
    assert_listed_with({ q: "bordeaux", region: "nouvelle-aquitaine" }, @brasserie, @nouveau)
    assert_listed_with({ q: "paris", region: "nouvelle-aquitaine" })

    # Seules les régions qui ont un restaurant publié sont proposées, quels que soient les filtres.
    get restaurants_path(region: "bretagne")
    assert_equal [ "", "auvergne-rhone-alpes", "ile-de-france", "nouvelle-aquitaine" ], css_select("#region option").pluck("value")
    assert_select "#region option[selected][value=bretagne]", count: 0
    get restaurants_path(region: "ile-de-france")
    assert_select "#region option[selected][value=ile-de-france]", "Île-de-France"
  end

  test "filtre du dernier biscuit vu : speculoos, autre chose, rien, pas encore de tasse" do
    Visit.delete_all
    play(@bistrot, love: 1, accompaniment: "speculoos", created_at: 2.days.ago)
    play(@bistrot, stop: 1, accompaniment: "other", created_at: 1.day.ago) # la dernière compte
    play(@petit_cafe, love: 1, accompaniment: "speculoos")
    play(@nouveau, stop: 1, accompaniment: "nothing")
    counted_visit(member("stop", "attente"), @brasserie, accompaniment: "other", moderated: false) # en attente : pas encore vue

    assert_listed_with({ biscuit: "other" }, @bistrot)
    assert_listed_with({ biscuit: "speculoos" }, @petit_cafe)
    assert_listed_with({ biscuit: "nothing" }, @nouveau)
    assert_listed_with({ biscuit: "none" }, @brasserie)
    assert_listed_with({ biscuit: "other", q: "paris" }, @bistrot)
    assert_listed_with({ biscuit: "other", region: "nouvelle-aquitaine" })
    assert_listed_with({ biscuit: "inconnu" }, @bistrot, @brasserie, @nouveau, @petit_cafe)

    get restaurants_path(biscuit: "speculoos")
    assert_select "#restaurant_#{@petit_cafe.id} p.adv.adv-speculoos span", "Dernière tasse : avec un speculoos"
    assert_select "input[name=biscuit][value=speculoos][checked]"
    assert_select "input[name=biscuit][type=radio]", count: 5
    assert_no_match(/\d,\d|\d\.\d/, css_select("#restaurants-list").text) # pas de note brute
  end

  test "pages de 24 : liens qui gardent les filtres, au plus 200 pages, une page inconnue vaut la première" do
    30.times { |n| Restaurant.create!(name: "Café numéro #{format('%02d', n)}", address: "#{n} rue Neuve, 69001 Lyon", latitude: 45.7, longitude: 4.8, moderated: true) }

    get restaurants_path(q: "numéro")
    assert_equal 24, css_select("#restaurants-list > li").size
    assert_select "#restaurants-list > li:first-child", text: /Café numéro 00/
    assert_select "nav[aria-label=?] a[rel=next][href=?]", "Pages de la liste", restaurants_path(q: "numéro", page: 2, anchor: "liste"), "Restaurants suivants"
    assert_select "a[rel=prev]", count: 0

    get restaurants_path(q: "numéro", page: 2)
    assert_equal 6, css_select("#restaurants-list > li").size
    assert_select "#restaurants-list > li:first-child", text: /Café numéro 24/
    assert_select "#restaurants-list[aria-label=?]", "Restaurants, page 2"
    assert_select "a[rel=prev][href=?]", restaurants_path(q: "numéro", anchor: "liste"), "Restaurants précédents"
    assert_select "a[rel=next]", count: 0

    assert_equal list_ids(q: "numéro"), list_ids(q: "numéro", page: "x")
    assert_equal list_ids(q: "numéro"), list_ids(q: "numéro", page: "-3")
    assert_equal list_ids(q: "numéro"), list_ids(q: "numéro", page: [ "2" ])
    get restaurants_path(q: "numéro", page: 99_999) # plus de 4 chiffres : la première page
    assert_equal 24, css_select("#restaurants-list > li").size
    get restaurants_path(q: "numéro", page: 200)
    assert_response :success
    assert_select "#no-results"
  end

  test "nombre de requêtes constant, avec ou sans filtre, pour la liste comme pour la zone" do
    play(@bistrot, stop: 3, love: 3)
    paths = [ restaurants_path, restaurants_path(q: "café"), restaurants_path(region: "ile-de-france"), restaurants_path(biscuit: "other"), restaurants_path(biscuit: "none", q: "a b"),
              restaurants_path(format: :json, **WORLD), restaurants_path(format: :json, biscuit: "other", **WORLD), restaurants_path(format: :json, q: "bordeaux", **WORLD) ]
    paths.each { |path| get path }
    before = paths.map { |path| queries { get path } }

    40.times { |n| Restaurant.create!(name: "Café #{n}", address: "#{n} rue Neuve, 33000 Bordeaux", latitude: 44.8 + n / 1000.0, longitude: -0.5, moderated: true) }
    play(Restaurant.find_by!(name: "Café 3"), stop: 3, love: 3)
    after = paths.map { |path| queries { get path } }
    assert_equal before, after
    assert_operator before.max, :<=, 8
  end

  test "la page se lit sans JavaScript : un formulaire GET, la carte cachée jusqu'à son contrôleur" do
    get restaurants_path
    assert_select "form#restaurant-filters[method=get][action=?][role=search]", restaurants_path
    assert_select "form#restaurant-filters label[for=q]", "Nom ou ville"
    assert_select "form#restaurant-filters button[type=submit]:not([name])", "Filtrer"
    assert_select "section#carte[hidden][data-controller=map]"
    assert_select "#clear-filters", count: 0
    get restaurants_path(q: "bordeaux")
    assert_select "#clear-filters[href=?]", restaurants_path
  end

  test "la carte suit les filtres : l'adresse du JSON, et le cadre des restaurants retenus" do
    get restaurants_path(q: "bordeaux", region: "nouvelle-aquitaine", biscuit: "none", page: 2)
    url = css_select("[data-controller=map]").first["data-map-url-value"]
    assert_equal restaurants_path(format: :json, q: "bordeaux", region: "nouvelle-aquitaine", biscuit: "none"), url
    extent = JSON.parse(css_select("[data-controller=map]").first["data-map-extent-value"])
    assert_in_delta 44.826, extent[0][0], 0.0001
    assert_in_delta(-0.571, extent[0][1], 0.0001)
    assert_in_delta 44.852, extent[1][0], 0.0001
    assert_in_delta(-0.556, extent[1][1], 0.0001)

    get restaurants_path
    assert_equal "", css_select("[data-controller=map]").first["data-map-extent-value"]
    get restaurants_path(q: "introuvable")
    assert_equal "", css_select("[data-controller=map]").first["data-map-extent-value"]
  end

  test "lien « Restaurants » dans le menu, pour tous, dans les deux langues" do
    [ root_path, rules_path, restaurants_path ].each do |path|
      get path
      assert_select "nav a[href=?]", restaurants_path, "Restaurants"
    end
    sign_in_as users(:alice)
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "nav a[href=?]", restaurants_path, "Restaurants"
    get restaurants_path, headers: { "Accept-Language" => "en" }
    assert_select "h1", "Restaurants"
    assert_select "label[for=q]", "Name or town"
    assert_select "legend", "Latest cup"
    assert_select "#region option", "All regions"
    assert_select "#restaurant-filters button", "Filter"
  end

  # --- La carte : JSON par zone ---

  test "zone : seulement les restaurants de la zone, avec les champs affichés" do
    get restaurants_path(format: :json, south: 44, west: -1, north: 45, east: 0)
    assert_response :success
    body = response.parsed_body
    assert_equal [], body["clusters"]
    assert_equal [ "Brasserie du Coin", "Le Nouveau" ], body["restaurants"].pluck("name").sort
    assert_equal %w[address biscuit id latitude longitude name], body["restaurants"].first.keys.sort
    assert_kind_of Float, body["restaurants"].first["latitude"]

    get restaurants_path(format: :json, south: 45, west: 4, north: 46, east: 5)
    assert_equal [ "Le Petit Café" ], response.parsed_body["restaurants"].pluck("name")
    get restaurants_path(format: :json, south: 0, west: 0, north: 1, east: 1)
    assert_equal({ "restaurants" => [], "clusters" => [] }, response.parsed_body)

    # Les bornes comptent, et la zone suit les filtres.
    get restaurants_path(format: :json, q: "chartrons", south: 44, west: -1, north: 45, east: 0)
    assert_equal [ "Le Nouveau" ], response.parsed_body["restaurants"].pluck("name")
    get restaurants_path(format: :json, region: "ile-de-france", **WORLD)
    assert_equal [ "Bistrot Mixte" ], response.parsed_body["restaurants"].pluck("name")
    get restaurants_path(format: :json, biscuit: "other", **WORLD)
    assert_empty response.parsed_body["restaurants"]
  end

  test "zone : le dernier biscuit vu de chaque marqueur, sans note ni nom d'équipe" do
    play(@bistrot, stop: 3, love: 3, accompaniment: "other")
    get restaurants_path(format: :json, biscuit: "other", **WORLD)
    marker = response.parsed_body["restaurants"].sole
    assert_equal({ "state" => "other", "label" => "Dernière tasse : avec autre chose" }, marker["biscuit"])
    assert_no_match(/Stop|Love|enthusiasm/, response.body)
  end

  test "zone : rien d'un restaurant en attente ou refusé, même pour son auteur ou un admin" do
    [ nil, users(:alice), users(:diane) ].each do |user|
      sign_in_as user if user
      2.times do
        get restaurants_path(format: :json, **WORLD)
        assert_not_includes response.parsed_body["restaurants"].pluck("id"), @pending.id
        assert_no_match(/Pas Encore|Toulouse/, response.body)
        get restaurants_path(format: :json, south: 43, west: 1, north: 44, east: 2)
        assert_equal({ "restaurants" => [], "clusters" => [] }, response.parsed_body)
        get restaurants_path(q: "toulouse")
        assert_select "#restaurant_#{@pending.id}", count: 0
        @pending.reject!
      end
      delete sign_out_path if user
      @pending.update_columns(moderated: false, rejected_at: nil)
    end
  end

  test "zone : bornes manquantes, invalides ou renversées, refusées sans rien dire de plus" do
    get restaurants_path(format: :json)
    assert_response :bad_request
    assert_empty response.body

    bad = [
      WORLD.except(:east), WORLD.merge(south: "x"), WORLD.merge(south: ""), WORLD.merge(north: "NaN"), WORLD.merge(east: "Infinity"), WORLD.merge(west: "1e2"),
      WORLD.merge(west: "0x10"), WORLD.merge(south: "-91"), WORLD.merge(north: "90.5"), WORLD.merge(west: "-181"), WORLD.merge(east: "180.0001"),
      WORLD.merge(south: "1.12345678901"), WORLD.merge(north: "5' OR 1=1"), WORLD.merge(south: [ "1" ]), WORLD.merge(north: { a: 1 }),
      { south: 10, west: 0, north: 5, east: 1 }, { south: 10, west: 0, north: 10, east: 1 }, { south: 0, west: 10, north: 1, east: 5 }, { south: 0, west: 5, north: 1, east: 5 }
    ]
    bad.each do |zone|
      get restaurants_path(format: :json, **zone)
      assert_response :bad_request, zone.inspect
      assert_empty response.body
    end

    get restaurants_path(format: :json, south: "-90", west: "-180.0", north: "90", east: "+180") # « + » n'est pas permis
    assert_response :bad_request
    get restaurants_path(format: :json, south: "-90", west: "-180.0", north: "90", east: "180")
    assert_response :success
  end

  test "zone : jamais plus de 100 marqueurs ; au-delà, des groupes qui couvrent chacun leur zone" do
    rows = 150.times.map do |n|
      { name: "Café #{n}", address: "#{n} rue Neuve, 69001 Lyon", latitude: 45 + (n % 15) * 0.1, longitude: 4 + (n / 15) * 0.1, moderated: true, created_at: Time.current, updated_at: Time.current }
    end
    Restaurant.insert_all!(rows)

    get restaurants_path(format: :json, south: 44.9, west: 3.9, north: 46.6, east: 5.5)
    body = response.parsed_body
    assert_empty body["restaurants"]
    clusters = body["clusters"]
    assert_operator clusters.size, :<=, RestaurantList::GRID**2
    assert_equal Restaurant.where("latitude >= 44.9 AND latitude <= 46.6 AND longitude >= 3.9 AND longitude <= 5.5").count, clusters.sum { |c| c["count"] }
    assert_equal %w[bounds count latitude longitude], clusters.first.keys.sort
    clusters.each do |cluster|
      (south, west), (north, east) = cluster["bounds"]
      assert_operator south, :<=, cluster["latitude"]
      assert_operator cluster["latitude"], :<=, north
      assert_operator west, :<=, cluster["longitude"]
      assert_operator cluster["longitude"], :<=, east
    end

    # Une zone qui en contient moins de 100 montre ses marqueurs.
    get restaurants_path(format: :json, south: 44.95, west: 3.95, north: 45.25, east: 4.25)
    assert_includes 1..RestaurantList::MARKER_LIMIT, response.parsed_body["restaurants"].size
    assert_empty response.parsed_body["clusters"]

    # Une zone minuscule n'est jamais groupée, et ne dépasse pas la limite.
    Restaurant.insert_all!(Array.new(120) { |n| { name: "Foule #{n}", address: "Ici", latitude: 10, longitude: 10, moderated: true, created_at: Time.current, updated_at: Time.current } })
    get restaurants_path(format: :json, south: 9.9999, west: 9.9999, north: 10.0001, east: 10.0001)
    assert_equal RestaurantList::MARKER_LIMIT, response.parsed_body["restaurants"].size
    assert_empty response.parsed_body["clusters"]
  end

  test "zone : le même nombre de requêtes avec des marqueurs ou des groupes" do
    play(@bistrot, stop: 3, love: 3)
    markers = restaurants_path(format: :json, **WORLD)
    clustered = restaurants_path(format: :json, south: 44, west: 3, north: 47, east: 6)
    get markers
    get clustered
    before = [ queries { get markers }, queries { get clustered } ]
    Restaurant.insert_all!(Array.new(150) { |n| { name: "Café #{n}", address: "Ici", latitude: 45 + n / 100.0, longitude: 4.5, moderated: true, created_at: Time.current, updated_at: Time.current } })
    get restaurants_path(format: :json, south: 44, west: 3, north: 47, east: 6)
    assert_not_empty response.parsed_body["clusters"]
    assert_operator queries { get clustered }, :<=, before.max + 1
    assert_operator queries { get markers }, :<=, before.max + 1
  end

  test "limite de débit : la liste et la zone ensemble, 300 par minute et par réseau, quel que soit le format" do
    with_rate_limit_store(step: 30) do
      freeze_time do
        requests = [
          -> { get restaurants_path, headers: from("198.51.100.1") },
          -> { get restaurants_path(format: :json, **WORLD), headers: from("198.51.100.1") },
          -> { get restaurants_path(**WORLD), headers: from("198.51.100.1").merge("Accept" => "text/plain, application/json") },
          -> { get restaurants_path, headers: from("198.51.100.1").merge("Accept" => "text/plain, text/html") }
        ]
        assert_limited_to(10) { |n| requests[n % 4].call }
        requests.each { |request| request.call; assert_response :too_many_requests }

        requests[0].call
        assert_select "[role=alert]", I18n.t("errors.too_many_requests.message")
        requests[1].call
        assert_empty response.body
        get restaurants_path, headers: from("198.51.100.2")
        assert_response :success
      end
      travel 2.minutes do
        get restaurants_path(format: :json, **WORLD), headers: from("198.51.100.1")
        assert_response :success
      end
    end
  end

  test "accueil et fiches : 300 pages par minute et par réseau, chacun à part" do
    with_rate_limit_store(step: 30) do
      freeze_time do
        [ root_path, restaurant_path(@bistrot) ].each do |path|
          assert_limited_to(10) { get path, headers: from("198.51.100.1") }
          get path, headers: from("198.51.100.2")
          assert_response :success
        end
      end
    end
  end

  test "valeurs qui ne sont pas du texte : ignorées, jamais une erreur" do
    get restaurants_path, params: { q: { a: 1 }, region: [ "x" ], biscuit: { b: 2 }, page: { c: 3 } }
    assert_response :success
    get restaurants_path(format: :json, q: [ "a" ], region: { x: 1 }, **WORLD)
    assert_response :success
  end

  private

  def assert_limited_to(count)
    (1..count).each do |n|
      yield n
      assert_not_equal 429, response.status, "requête #{n}"
    end
    yield count + 1
    assert_response :too_many_requests
  end

  def from(ip)
    { "REMOTE_ADDR" => ip }
  end

  def play(restaurant, stop: 0, love: 0, **attributes)
    { "stop" => stop, "love" => love }.each do |team, count|
      count.times { counted_visit(member(team, "#{team}#{User.count}x"), restaurant, enthusiasm: 2, welcome: 1, ending: 1, **attributes) }
    end
  end

  def queries(&block)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &block)
    count
  end

  def list_ids(**filters)
    get restaurants_path(**filters)
    css_select("#restaurants-list > li > div").pluck("id")
  end

  def assert_listed(query, *restaurants)
    assert_listed_with({ q: query }, *restaurants)
  end

  def assert_listed_with(filters, *restaurants)
    get restaurants_path(**filters)
    assert_response :success
    assert_equal restaurants.map { |r| "restaurant_#{r.id}" }.sort, css_select("#restaurants-list > li > div").pluck("id").sort, filters.inspect
    assert_select "#no-results", count: restaurants.empty? ? 1 : 0
  end
end
