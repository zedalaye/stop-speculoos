require "test_helper"

class RestaurantsControllerTest < ActionDispatch::IntegrationTest
  # Toute la terre : le JSON de la carte demande toujours une zone.
  WORLD = { south: -90, west: -180, north: 90, east: 180 }.freeze

  test "la page des restaurants affiche la carte et la liste" do
    get restaurants_path
    assert_response :success

    # Conteneur de la carte Leaflet (app/javascript/controllers/map_controller.js),
    # qui charge ses marqueurs depuis l'API JSON.
    assert_select "[data-controller=map][data-map-url-value=?]", restaurants_path(format: :json)
    assert_select "#restaurants-list [id^=restaurant_]", count: Restaurant.moderated.count
    assert_select "#restaurant_#{restaurants(:petit_cafe).id}", text: /Le Petit Café/
  end

  test "« Ajouter une visite » : vers la visite, avec ou sans compte ; plus d'ajout de restaurant seul" do
    get root_path
    assert_select "nav a.btn[href=?][data-turbo=false]", new_visit_path, "Ajouter une visite"
    assert_select "#home-intro a#home-add-visit[href=?]", new_visit_path, "Ajouter une visite"
    assert_select "a", text: /Ajouter un restaurant/, count: 0

    sign_in_as users(:alice)
    [ root_path, rules_path, restaurant_path(restaurants(:bistrot)), visits_path ].each do |path|
      get path
      assert_select "nav a.btn[href=?][data-turbo=false]", new_visit_path, "Ajouter une visite"
      assert_select "a", text: /Ajouter un restaurant/, count: 0
    end
    get root_path
    assert_select "#home-intro a#home-add-visit[href=?]", new_visit_path, "Ajouter une visite"
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "nav a.btn[href=?]", new_visit_path, "Add a visit"
  end

  test "sans restaurant, la page affiche un état vide" do
    Restaurant.destroy_all
    get restaurants_path
    assert_response :success
    assert_select "#empty-state"
    assert_select "#restaurants-list", count: 0
  end

  test "l'API JSON de la carte renvoie la position et le dernier biscuit vu" do
    get restaurants_path(format: :json, **WORLD)
    assert_response :success
    assert_equal "application/json", response.media_type
    assert_equal %w[clusters restaurants], response.parsed_body.keys.sort

    markers = response.parsed_body.fetch("restaurants").index_by { |r| r["name"] }
    assert_equal Restaurant.moderated.count, markers.size

    petit_cafe = markers.fetch("Le Petit Café")
    assert_equal %w[address biscuit id latitude longitude name], petit_cafe.keys.sort
    assert_equal({ "state" => "pending", "label" => "Pas encore de tasse ici" }, petit_cafe["biscuit"])
    assert_in_delta 45.767, petit_cafe["latitude"].to_f, 0.0001
    assert_in_delta 4.834, petit_cafe["longitude"].to_f, 0.0001
  end

  test "l'ancienne adresse d'ajout mène à la nouvelle visite ; un restaurant ne s'ajoute plus seul" do
    get "/restaurants/new"
    assert_response :moved_permanently
    assert_redirected_to new_visit_path

    sign_in_as users(:alice)
    get "/restaurants/new"
    assert_redirected_to new_visit_path
    assert_no_difference -> { Restaurant.count } do
      post "/restaurants", params: { restaurant: restaurant_params }
    end
    assert_response :not_found
  end

  test "un restaurant en attente ou refusé : jamais dans la liste ni la carte ; sa fiche et ses visites pour l'auteur et les admins" do
    restaurant = restaurants(:en_attente)
    visit = Visit.create!(user: users(:alice), restaurant: restaurant, **rated, moderated: true)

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
        assert_not_listed restaurant # la page Restaurants ne montre que les restaurants publiés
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
    get restaurants_path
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

  test "la fiche affiche les seules visites validées" do
    get restaurant_path(restaurants(:bistrot))
    assert_response :success
    assert_select "h1", "Bistrot Mixte"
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

  test "la fiche d'un restaurant sans visite donne le coup d'envoi, sans jauge" do
    get restaurant_path(restaurants(:nouveau))
    assert_response :success
    assert_select "#latest-biscuit .adv.adv-pending", text: "Pas encore de tasse ici"
    assert_select "#visitor-review p", "Pas encore d'avis. Ajoute ta visite et donne le tien\u00a0!"
    assert_select "svg.scene, #team-scores, .match", count: 0
    assert_select "#visits-list", count: 0
  end

  test "carte, liste et fiche donnent le même dernier biscuit vu, avec ou sans compte ; la date sur la fiche" do
    restaurant = restaurants(:nouveau)
    play(restaurant, love: 1, accompaniment: "speculoos", created_at: 3.days.ago)
    assert_biscuit_everywhere restaurant, "speculoos", "Dernière tasse : avec un speculoos"
    assert_select "#latest-biscuit p", "Vue le #{I18n.l(Visit.day_of(3.days.ago), format: :visit)}"

    guest_visit("stop", restaurant, accompaniment: "other", created_at: 2.days.ago)
    assert_biscuit_everywhere restaurant, "other", "Dernière tasse : avec autre chose"
    play(restaurant, stop: 1, accompaniment: "nothing", created_at: 1.day.ago)
    assert_biscuit_everywhere restaurant, "nothing", "Latest cup: with nothing", "en"

    # Ni en attente, ni sans photo.
    counted_visit(member("love", "attente"), restaurant, accompaniment: "speculoos", moderated: false)
    Visit.create!(user: member("love", "sansphoto"), restaurant: restaurant, accompaniment: "speculoos", moderated: true)
    assert_biscuit_everywhere restaurant, "nothing", "Dernière tasse : sans rien"
  end

  test "l'avis des visiteurs : la réponse la plus proche de la moyenne, par question, la dernière visite de chacun" do
    restaurant = restaurants(:nouveau)
    fan = member("stop", "fidele")
    counted_visit(fan, restaurant, enthusiasm: 0, welcome: 0, ending: 0, created_at: 3.days.ago) # remplacée
    counted_visit(fan, restaurant, enthusiasm: 2, welcome: 2, ending: nil, created_at: 1.day.ago)
    counted_visit(member("love", "amie"), restaurant, enthusiasm: 1, welcome: 2, ending: nil, attentiveness: 0)
    guest_visit("love", restaurant, enthusiasm: 0, welcome: 0, ending: 0, atmosphere: 0) # sans compte : pas dans l'avis
    old = counted_visit(member("love", "ancienne"), restaurant, created_at: 5.days.ago)
    old.update_columns(answer_scale: 1, enthusiasm: 0, welcome: 0, ending: 0, atmosphere: 0) # ancienne échelle : pas dans l'avis
    counted_visit(member("love", "attente"), restaurant, enthusiasm: 0, moderated: false)

    get restaurant_path(restaurant)
    assert_select "#visitor-review h3", "L'avis des visiteurs"
    assert_select "#visitor-review p", "D'après 2 personnes, la dernière visite de chacune"
    shown = css_select("#visitor-review dd").to_h { |answer| [ answer["data-question"], answer.text.squish ] }
    assert_equal({ "enthusiasm" => "Mieux que ce que j'attendais (2 réponses)", # 2 et 1 : 1,5
                   "welcome" => "Mieux que ce que j'attendais (2 réponses)",
                   "attentiveness" => "Moins bien que ce que j'attendais (1 réponse)" }, shown)

    get restaurant_path(restaurant), headers: { "Accept-Language" => "en" }
    assert_select "#visitor-review dd[data-question=welcome]", text: /Better than I expected \(2 answers\)/
  end

  test "l'avis des visiteurs, sans réponse : le dire" do
    counted_visit(member("love", "muet"), restaurants(:nouveau), enthusiasm: nil, welcome: nil, ending: nil)
    get restaurant_path(restaurants(:nouveau))
    assert_select "#latest-biscuit .adv-nothing"
    assert_select "#visitor-review dl", count: 0
    assert_select "#visitor-review p", "Pas encore d'avis. Ajoute ta visite et donne le tien\u00a0!"
  end

  test "carte : une icône par état, des libellés traduits, aucun service externe" do
    get restaurants_path, headers: { "Accept-Language" => "en" }
    %w[speculoos other nothing pending hidden].each { |name| assert_select "[data-controller=map] template[data-map-target=icon][data-name=#{name}]" }
    labels = JSON.parse(css_select("[data-controller=map]").first["data-map-labels-value"])
    assert_equal({ "zoomIn" => "Zoom in", "zoomOut" => "Zoom out", "close" => "Close", "contributors" => "contributors" }, labels.slice("zoomIn", "zoomOut", "close", "contributors"))
    assert_equal %w[close cluster contributors more unavailable zoomIn zoomOut], labels.keys.sort
  end

  test "liste : icône et libellé du dernier biscuit vu, aux couleurs de l'équipe qu'il arrange" do
    restaurant = restaurants(:nouveau)
    play(restaurant, stop: 1, accompaniment: "other")
    play(restaurants(:bistrot), love: 1, accompaniment: "speculoos")
    get restaurants_path
    assert_select "#restaurant_#{restaurant.id} p.adv.adv-other svg[aria-hidden=true]"
    assert_select "#restaurant_#{restaurant.id} p.adv span", "Dernière tasse : avec autre chose"
    assert_select "#restaurant_#{restaurants(:bistrot).id} p.adv.adv-speculoos svg"
    assert_select "#restaurant_#{restaurants(:petit_cafe).id} p.adv.adv-pending svg"
  end

  test "accueil : le mot aux grincheux et les slogans des deux équipes, dans les deux langues" do
    get root_path
    assert_select "#grumps h2", "Pas de boisson chaude à la fin du repas ?"
    assert_select "#grumps p", "Alors ce match n'est pas le tien, et on t'aime quand même. Ici, on note le café, le thé, le chocolat ou l'infusion, et ce qui vient avec. Sans tasse, pas de note !"
    assert_select "#home-teams li", text: /Stop Speculoos\s+« Surprenez-moi ! »\s+Tout, sauf toujours le même biscuit\./
    assert_select "#home-teams li", text: /Love Speculoos\s+« Touche pas à mon speculoos ! »\s+Un café sans speculoos, c'est pas pareil\./
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#grumps h2", "No hot drink at the end of your meal?"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "grand match en tête de l'accueil, sans compte, dans les deux langues" do
    get root_path
    assert_response :success
    # La présentation et les boutons, puis le grand match : à l'écran comme au clavier.
    assert_select "main #home-intro + #grand-match + #galerie"
    assert_select "main .order-first", count: 0
    assert_select "#home-intro #presentation", "Il y a ceux qui adorent leur speculoos avec le café, et ceux qui rêvent d'autre chose. Choisis ton équipe, note tes fins de repas au restaurant, et voyons qui l'emporte."
    assert_select "#home-intro a.btn[href=?]", sign_up_path, "Je choisis mon équipe"
    assert_select "#home-intro a[href=?]", rules_path, "Règles"
    assert_select "main h1", count: 1, text: "Un p’tit café\u00a0?"
    assert_equal %w[h1 h2], css_select("main h1, main h2").first(2).map(&:name)
    assert_equal "Le grand match", css_select("main h2").first.text
    assert_select "main h1 + p", "Pour ou contre le speculoos avec le café\u00a0?"
    assert_select "#grand-match h2", "Le grand match"
    assert_select "#grand-match p", "Speculoos ou autre chose avec le café\u00a0? Chaque tasse acceptée rapporte des points à son équipe."
    assert_select "#grand-match h2 ~ p, #grand-match p.grand-match-label ~ svg.scene[aria-hidden=true] ~ #grand-match-scores"
    assert_select "#grand-match .grand-match-label.adv-pending", "Le grand match commence : la première tasse acceptée ouvre le score\u00a0!"
    assert_select "#grand-match-scores .score-value", text: "0", count: 2
    assert_select "#grand-match-scores .recent-points", text: "0 ces 7 derniers jours", count: 2
    assert_select "#grand-match .rope[transform=?]", "translate(0 0)"
    assert_select "#grand-match a[href=?]", rules_path(anchor: "points"), "Comment sont comptés les points\u00a0?"
    assert_select "main a[href=?]", sign_up_path, "Je choisis mon équipe"

    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#grand-match h2", "The big match"
    assert_select "#grand-match .grand-match-label", "The big match is kicking off: the first approved cup opens the score!"
    assert_select "#grand-match-scores .recent-points", text: "0 in the last 7 days", count: 2
    assert_select "main a[href=?]", sign_up_path, "Pick my team"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "accueil connecté : l'accroche et le grand match, sans présentation ni bouton d'inscription" do
    sign_in_as users(:alice)
    get root_path
    assert_select "#home-intro #tagline + p > a#home-add-visit:only-child[href=?]", new_visit_path
    assert_select "#presentation", count: 0
    assert_select "#home-intro a", count: 1
    assert_select "main a[href=?]", sign_up_path, count: 0
    assert_select "#home-intro + #grand-match"
  end

  test "fiche : le lien vers les points des règles, dans les deux langues" do
    get restaurant_path(restaurants(:bistrot))
    assert_select "#restaurant-review a[href=?]", rules_path(anchor: "points"), "Comment sont comptés les points\u00a0?"
    get restaurant_path(restaurants(:bistrot)), headers: { "Accept-Language" => "en" }
    assert_select "#restaurant-review a[href=?]", rules_path(anchor: "points"), "How are points counted?"
    get rules_path
    assert_select "section#points"
  end

  test "grand match : l'équipe en tête et son avance, la corde de son côté, les totaux" do
    play(restaurants(:nouveau), love: 2, accompaniment: "speculoos") # 2 × (5 + 1 + 10)
    play(restaurants(:brasserie), stop: 1, accompaniment: "other")   # 7 + 1 + 10
    get root_path
    assert_select "#grand-match .grand-match-label.adv-love svg[aria-hidden=true] ~ span", "Love Speculoos mène le grand match, de 14 points\u00a0!"
    assert_operator css_select("#grand-match .rope").sole["transform"][/-?\d+/].to_i, :>, 0
    assert_select "#grand-match-scores [data-team=love] .score-value", "32"
    assert_select "#grand-match-scores [data-team=stop] .score-value", "18"
    assert_select "#grand-match-scores [data-team=love]", text: /32\s+points/

    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#grand-match .grand-match-label", "Love Speculoos leads the big match by 14 points!"
    assert_select "#grand-match-scores [data-team=love] .recent-points", "32 in the last 7 days"
  end

  test "grand match : Stop mène, ou égalité" do
    play(restaurants(:nouveau), stop: 1, love: 1)
    get root_path
    assert_select "#grand-match .grand-match-label.adv-stop", "Stop Speculoos mène le grand match, de 3 points\u00a0!"
    assert_operator css_select("#grand-match .rope").sole["transform"][/-?\d+/].to_i, :<, 0

    # Sans compte : un point de chaque côté.
    Visit.destroy_all
    guest_visit("stop", restaurants(:nouveau))
    guest_visit("love", restaurants(:bistrot))
    get root_path
    assert_select "#grand-match .grand-match-label.adv-draw", "Égalité parfaite, tout reste à jouer\u00a0!"
    assert_select "#grand-match .rope[transform=?]", "translate(0 0)"
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#grand-match .grand-match-label", "Dead even, still everything to play for!"
  end

  test "grand match : la tendance compte les derniers jours seulement" do
    play(restaurants(:nouveau), stop: 1, created_at: 10.days.ago) # 4 + 1 + 10
    play(restaurants(:bistrot), stop: 1, accompaniment: "other")  # 7 + 1 + 10
    get root_path
    assert_select "#grand-match-scores [data-team=stop] .score-value", "33"
    assert_select "#grand-match-scores [data-team=stop] .recent-points", "18 ces 7 derniers jours"
  end

  test "grand match : ni restaurant ni pseudo, et des requêtes en nombre constant" do
    play(restaurants(:nouveau), stop: 3, love: 3)
    get root_path # premier affichage : chargements uniques
    queries = capture_queries { get root_path }.size
    assert_operator queries, :>, 0
    play(restaurants(:bistrot), stop: 3, love: 3)
    8.times { |n| Restaurant.create!(name: "Adresse #{n}", address: "#{n} rue Neuve", latitude: 1, longitude: 1, moderated: true) }
    assert_equal queries, capture_queries { get root_path }.size

    block = css_select("#grand-match").to_s
    (Restaurant.pluck(:name) + User.where.not(username: nil).pluck(:username)).each { |name| assert_not_includes block, name }
    assert_equal [ rules_path(anchor: "points") ], css_select("#grand-match a").map { |link| link["href"] }
  end

  test "ni rouge, ni vert, ni pourcentage dans la liste, la carte et la fiche" do
    play(restaurants(:bistrot), stop: 3, love: 3)
    [ root_path, restaurants_path, restaurant_path(restaurants(:bistrot)) ].each do |path|
      get path
      assert_select "main" do |main|
        # Seul l'argument de l'équipe Love, tel quel, parle d'un café « sans speculoos ».
        text = main.to_s.gsub(I18n.t("teams.pitches.love", locale: :fr), "")
        assert_no_match(/(red|green|orange|emerald)-\d|sans speculoos|\d ?%/, text)
      end
    end
    script = Rails.root.join("app/javascript/controllers/map_controller.js").read
    assert_no_match(/green|red-|orange|#10b981|#ef4444|speculoos/, script)
  end

  test "le JSON n'expose ni pseudo ni réponse individuelle" do
    play(restaurants(:bistrot), stop: 3, love: 1)
    get restaurants_path(format: :json, **WORLD)
    response.parsed_body.fetch("restaurants").each { |restaurant| assert_equal %w[label state], restaurant["biscuit"].keys.sort }
    assert_no_match(/username|stop\d|accompaniment|enthusiasm/, response.body)
    User.where.not(username: nil).pluck(:username).each { |username| assert_not_includes response.body, username }
  end

  test "restaurant en attente ou refusé : un badge, ni biscuit ni avis" do
    restaurant = restaurants(:en_attente)
    play(restaurant, stop: 3, love: 3)
    sign_in_as users(:alice)
    2.times do
      get restaurant_path(restaurant)
      assert_select "#restaurant-status"
      assert_select "#restaurant-review", count: 0
      assert_not_listed restaurant
      restaurant.reject!
    end
  end

  test "pas de requête par restaurant ni par visite" do
    play(restaurants(:nouveau), stop: 1)
    paths = [ root_path, restaurants_path, restaurants_path(format: :json, **WORLD), restaurant_path(restaurants(:nouveau)) ]
    paths.each { |path| get path }
    before = paths.map { |path| queries { get path } }

    5.times { |n| Restaurant.create!(name: "Café #{n}", address: "Ici", latitude: n, longitude: n, moderated: true) }
    Restaurant.published.each { |restaurant| play(restaurant, stop: 2, love: 4) }
    assert_equal before, paths.map { |path| queries { get path } }
  end

  test "sans restaurant, l'état vide est traduit" do
    Restaurant.destroy_all
    get restaurants_path, headers: { "Accept-Language" => "en" }
    assert_select "#empty-state", text: /No restaurant yet/
  end

  test "le bouton d'ajout de visite : pour tous dans un restaurant publié, sans compte jamais ailleurs" do
    path = new_restaurant_visit_path(restaurants(:bistrot))
    get restaurant_path(restaurants(:bistrot))
    assert_select "a#add-visit[href=?]", path, text: "Ajouter une visite"
    assert_select "main a[href=?]", sign_in_path, "Tu as un compte\u00a0? Connecte-toi : ta visite rapportera plus de points."

    sign_in_as users(:alice)
    get restaurant_path(restaurants(:bistrot))
    assert_select "a[href=?]", path, text: "Ajouter une visite"
    get restaurant_path(restaurants(:en_attente))
    assert_select "a#add-visit[href=?]", new_restaurant_visit_path(restaurants(:en_attente))
    delete sign_out_path

    get restaurant_path(restaurants(:en_attente))
    assert_response :not_found
  end

  test "la fiche est traduite en anglais" do
    get restaurant_path(restaurants(:bistrot)), headers: { "Accept-Language" => "en" }
    assert_select "#restaurant-review", text: /No cup here yet/
    assert_select "#restaurant-review", text: /No opinion yet/
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "un restaurant inconnu donne une 404" do
    get restaurant_path(id: 0)
    assert_response :not_found
  end

  test "la liste mène à la fiche" do
    get restaurants_path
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

  private

  # Requêtes SQL du bloc, celles servies par le cache de requêtes comprises.
  def capture_queries
    queries = []
    record = ->(*, payload) { queries << payload[:sql] unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record") { yield }
    queries
  end

  # Ajoute des visites qui rapportent, chacune d'une nouvelle personne. Par défaut, sans
  # accompagnement et avec trois réponses : 4 + 1 pour Stop, 1 + 1 pour Love, plus la bienvenue.
  def play(restaurant, stop: 0, love: 0, **attributes)
    { "stop" => stop, "love" => love }.each do |team, count|
      count.times { counted_visit(member(team, "#{team}#{User.count}x"), restaurant, enthusiasm: 2, welcome: 1, ending: 1, **attributes) }
    end
  end

  # La liste, la carte et la fiche donnent le même dernier biscuit vu.
  def assert_biscuit_everywhere(restaurant, state, label, locale = "fr")
    headers = { "Accept-Language" => locale }
    get restaurants_path(format: :json, **WORLD), headers: headers
    biscuit = response.parsed_body.fetch("restaurants").find { |r| r["id"] == restaurant.id }.fetch("biscuit")
    assert_equal({ "state" => state, "label" => label }, biscuit)

    get restaurants_path, headers: headers
    assert_select "#restaurant_#{restaurant.id} .biscuit .adv-#{state}", text: label

    get restaurant_path(restaurant), headers: headers
    assert_select "#latest-biscuit .adv-#{state} span", label
  end

  def queries(&block)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &block)
    count
  end

  def assert_not_listed(restaurant)
    get restaurants_path
    assert_select "#restaurant_#{restaurant.id}", count: 0
    assert_no_match restaurant.name, response.body
    get restaurants_path(format: :json, **WORLD)
    assert_not_includes response.parsed_body.fetch("restaurants").pluck("id"), restaurant.id
  end

  def restaurant_params
    { name: "Café des Arts", address: "6 rue des Arts, 31000 Toulouse", latitude: "43.6045", longitude: "1.4440" }
  end
end
