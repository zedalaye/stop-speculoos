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
    assert_select "a[href=?]", new_restaurant_path
  end

  test "sans restaurant, la page affiche un état vide" do
    Restaurant.destroy_all
    get root_path
    assert_response :success
    assert_select "#empty-state"
    assert_select "#restaurants-list", count: 0
  end

  test "l'API JSON de la carte renvoie la position et le match" do
    get restaurants_path(format: :json)
    assert_response :success
    assert_equal "application/json", response.media_type

    markers = response.parsed_body.index_by { |r| r["name"] }
    assert_equal Restaurant.moderated.count, markers.size

    petit_cafe = markers.fetch("Le Petit Café")
    assert_equal %w[address id latitude longitude match name], petit_cafe.keys.sort
    assert_equal({ "advantage" => nil, "label" => "Le match n'a pas commencé. Donne le coup d'envoi !" }, petit_cafe["match"])
    assert_in_delta 45.767, petit_cafe["latitude"].to_f, 0.0001
    assert_in_delta 4.834, petit_cafe["longitude"].to_f, 0.0001
  end

  test "le formulaire d'ajout est réservé aux personnes connectées" do
    get new_restaurant_path
    assert_redirected_to sign_in_path

    assert_no_difference -> { Restaurant.count } do
      post restaurants_path, params: { restaurant: { name: "Intrus", address: "Ailleurs", latitude: 1, longitude: 1 } }
    end
    assert_redirected_to sign_in_path
  end

  test "le formulaire d'ajout a sa page" do
    sign_in_as users(:alice)
    get new_restaurant_path
    assert_response :success
    assert_select "main form[action=?]", restaurants_path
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

  test "ajout invalide : formulaire réaffiché avec les erreurs" do
    sign_in_as users(:alice)
    assert_no_difference -> { Restaurant.count } do
      post restaurants_path, params: { restaurant: restaurant_params.merge(name: "", latitude: "") }
    end
    assert_response :unprocessable_entity
    assert_select "main form[action=?]", restaurants_path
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

  test "la fiche d'un restaurant sans visite donne le coup d'envoi" do
    get restaurant_path(restaurants(:nouveau))
    assert_response :success
    assert_select ".match .match-label.adv-pending", text: "Le match n'a pas commencé. Donne le coup d'envoi !"
    assert_select "svg.scene[aria-hidden=true] g.rope[transform='translate(0 0)']"
    assert_select "#team-scores, #strong-points", count: 0
    assert_select "#visits-list", count: 0
  end

  test "carte, liste et fiche donnent le même avantage, les notes sur la fiche seule" do
    restaurant = restaurants(:nouveau)
    play(restaurant, love: 3)
    assert_match_everywhere restaurant, "Le match commence : encore 3 avis Stop Speculoos.", [ [ "love", "1,8" ] ]
    play(restaurant, stop: 2)
    assert_match_everywhere restaurant, "Le match commence : encore 1 avis Stop Speculoos.", [ [ "love", "1,8" ] ]
    play(restaurant, stop: 1)
    assert_match_everywhere restaurant, "Avantage Stop Speculoos", [ [ "stop", "4,8" ], [ "love", "1,8" ] ]
    assert_match_everywhere restaurant, "Advantage Stop Speculoos", [ [ "stop", "4.8" ], [ "love", "1.8" ] ], "en"
    play(restaurant, love: 3, accompaniment: "speculoos")
    assert_match_everywhere restaurant, "Match nul", [ [ "stop", "4,8" ], [ "love", "4,8" ] ]
    play(restaurant, love: 1, accompaniment: "speculoos", enthusiasm: 0, welcome: 0, ending: 0)
    assert_match_everywhere restaurant, "Match nul", [ [ "stop", "4,8" ], [ "love", "5,0" ] ]
  end

  test "au début du match, les avis qui manquent aux deux équipes" do
    play(restaurants(:nouveau), stop: 1)
    assert_match_everywhere restaurants(:nouveau), "Le match commence : encore 2 avis Stop Speculoos et 3 avis Love Speculoos.", []
    assert_match_everywhere restaurants(:nouveau), "The match is starting: 2 more Stop Speculoos reviews and 3 more Love Speculoos reviews to go.", [], "en"
  end

  test "avantage : la corde glisse vers l'équipe en tête, avec son icône et ses couleurs" do
    restaurant = restaurants(:nouveau)
    play(restaurant, stop: 3, love: 3) # Stop 4,8 et Love 1,8
    assert_gauge restaurant, "stop", "Avantage Stop Speculoos", -70

    play(restaurants(:petit_cafe), stop: 3)
    play(restaurants(:petit_cafe), love: 3, accompaniment: "speculoos", enthusiasm: 3, welcome: 3, ending: 3) # Love 10
    assert_gauge restaurants(:petit_cafe), "love", "Avantage Love Speculoos", 70
  end

  test "match nul : corde au milieu, les deux notes" do
    restaurant = restaurants(:nouveau)
    play(restaurant, stop: 3, love: 3) # Love : trois avis à 1,8
    play(restaurant, love: 3, accompaniment: "speculoos") # et trois à 7,8 : 4,8 comme Stop
    assert_gauge restaurant, "draw", "Match nul", 0
    assert_select "#team-scores .score-value", count: 2
  end

  test "ça commence : corde au milieu, la note déjà disponible et les avis qui manquent" do
    restaurant = restaurants(:nouveau)
    play(restaurant, stop: 2, love: 3)
    assert_gauge restaurant, "pending", "Le match commence : encore 1 avis Stop Speculoos.", 0
    assert_select "#team-scores [data-team=stop] .score-missing", "Encore 1 avis"
    assert_select "#team-scores [data-team=stop] .score-value", count: 0
    assert_select "#team-scores [data-team=love] .score-value", "1,8"
    assert_select "#team-scores [data-team=love] .score-missing", count: 0
  end

  test "points forts avant les deux notes, après l'avantage ; absents sinon" do
    restaurant = restaurants(:nouveau)
    play(restaurant, stop: 2, love: 1, enthusiasm: 2, welcome: 3, ending: 3, attentiveness: 3)
    get restaurant_path(restaurant)
    assert_equal [ "L'accueil", "Les petits soins" ], css_select("#strong-points li").map(&:text)
    assert_select "#strong-points h3", "Ici, on fond pour"
    assert_select ".match svg.scene ~ .match-label ~ #strong-points ~ #team-scores"
    get restaurant_path(restaurant), headers: { "Accept-Language" => "en" }
    assert_select "#strong-points li", "The welcome"

    get restaurant_path(restaurants(:petit_cafe))
    assert_select "#strong-points", count: 0
  end

  test "carte : une icône par état, des libellés traduits, aucun service externe" do
    get root_path, headers: { "Accept-Language" => "en" }
    %w[stop love draw pending hidden].each { |name| assert_select "[data-controller=map] template[data-map-target=icon][data-name=#{name}]" }
    labels = JSON.parse(css_select("[data-controller=map]").first["data-map-labels-value"])
    assert_equal({ "zoomIn" => "Zoom in", "zoomOut" => "Zoom out", "close" => "Close", "contributors" => "contributors" }, labels)
  end

  test "liste : icône et libellé de l'avantage, aux couleurs de l'équipe" do
    restaurant = restaurants(:nouveau)
    play(restaurant, stop: 3, love: 3)
    get root_path
    assert_select "#restaurant_#{restaurant.id} p.adv.adv-stop svg[aria-hidden=true]"
    assert_select "#restaurant_#{restaurant.id} p.adv span", "Avantage Stop Speculoos"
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
    # La présentation et le bouton, puis le grand match : à l'écran comme au clavier.
    assert_select "main #home-intro + #grand-match + #home-teams"
    assert_select "main .order-first", count: 0
    assert_select "#home-intro #presentation", "Il y a ceux qui adorent leur speculoos avec le café, et ceux qui rêvent d'autre chose. Choisis ton équipe, note tes fins de repas au restaurant, et voyons qui l'emporte."
    assert_select "#home-intro a.btn[href=?]", sign_up_path, "Je choisis mon équipe"
    assert_select "#home-intro a[href=?]", rules_path, "Règles"
    assert_select "main h1", count: 1, text: "Un p’tit café\u00a0?"
    assert_equal %w[h1 h2], css_select("main h1, main h2").first(2).map(&:name)
    assert_equal "Le grand match", css_select("main h2").first.text
    assert_select "main h1 + p", "Pour ou contre le speculoos avec le café\u00a0?"
    assert_select "#grand-match h2", "Le grand match"
    assert_select "#grand-match p", "Speculoos ou autre chose avec le café\u00a0? Toutes les tasses, tous les restaurants."
    assert_select "#grand-match h2 ~ p, #grand-match p.grand-match-label ~ svg.scene[aria-hidden=true] ~ #grand-match-scores"
    assert_select "#grand-match .grand-match-label.adv-pending", "Le grand match commence\u00a0!"
    assert_select "#grand-match-scores .score-missing", text: "Encore 3 personnes", count: 2
    assert_select "#grand-match .rope[transform=?]", "translate(0 0)"
    assert_select "main a[href=?]", sign_up_path, "Je choisis mon équipe"

    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#grand-match h2", "The big match"
    assert_select "#grand-match .grand-match-label", "The big match is kicking off!"
    assert_select "#grand-match-scores .score-missing", text: "3 more people to go", count: 2
    assert_select "main a[href=?]", sign_up_path, "Pick my team"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "accueil connecté : l'accroche et le grand match, sans présentation ni bouton d'inscription" do
    sign_in_as users(:alice)
    get root_path
    assert_select "#home-intro #tagline + *", count: 0
    assert_select "#presentation", count: 0
    assert_select "#home-intro a", count: 0
    assert_select "main a[href=?]", sign_up_path, count: 0
    assert_select "#home-intro + #grand-match"
  end

  test "fiche : la légende renvoie aux points des règles, dans les deux langues" do
    get restaurant_path(restaurants(:bistrot))
    assert_select "#match-legend p", "Les deux équipes notent le même restaurant. Le speculoos, ou ce qui le remplace, compte plus que tout le reste."
    assert_select "#match-legend a[href=?]", rules_path(anchor: "points"), "Comment sont comptés les points\u00a0?"
    # La légende ne reste vraie que si le biscuit pèse plus que le soin.
    assert_operator Scoring::BISCUIT_WEIGHT, :>, 1/2r
    get restaurant_path(restaurants(:bistrot)), headers: { "Accept-Language" => "en" }
    assert_select "#match-legend a[href=?]", rules_path(anchor: "points"), "How are points counted?"
    get rules_path
    assert_select "section#points"
  end

  test "grand match : l'équipe en tête, la corde de son côté, les notes et leurs avis" do
    play(restaurants(:nouveau), stop: 0, love: 3, accompaniment: "speculoos")
    play(restaurants(:brasserie), stop: 3, love: 0, accompaniment: "speculoos")
    get root_path
    assert_select "#grand-match .grand-match-label.adv-love svg[aria-hidden=true] ~ span", "Love Speculoos mène le grand match\u00a0!"
    assert_operator css_select("#grand-match .rope").sole["transform"][/-?\d+/].to_i, :>, 0
    assert_select "#grand-match-scores [data-team=love] .score-value", /\A\d+,\d\z/
    assert_select "#grand-match-scores [data-team=stop] .review-count", "3 avis"
    assert_select "#grand-match-scores [data-team=love] .review-count", "3 avis"

    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#grand-match .grand-match-label", "Love Speculoos leads the big match!"
    assert_select "#grand-match-scores [data-team=love] .review-count", "3 reviews"
  end

  test "grand match : Stop mène, ou match nul" do
    play(restaurants(:nouveau), stop: 3, love: 3)
    get root_path
    assert_select "#grand-match .grand-match-label.adv-stop", "Stop Speculoos mène le grand match\u00a0!"
    assert_operator css_select("#grand-match .rope").sole["transform"][/-?\d+/].to_i, :<, 0

    # Un speculoos pour Stop et rien pour Love : 0 de biscuit des deux côtés.
    Visit.destroy_all
    play(restaurants(:nouveau), stop: 3, accompaniment: "speculoos")
    play(restaurants(:bistrot), love: 3)
    get root_path
    assert_select "#grand-match .grand-match-label.adv-draw", "Match nul, tout reste à jouer\u00a0!"
    assert_select "#grand-match .rope[transform=?]", "translate(0 0)"
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#grand-match .grand-match-label", "All square, still everything to play for!"
  end

  test "grand match : il manque une personne à une équipe, la note de l'autre s'affiche" do
    play(restaurants(:nouveau), stop: 2, love: 3)
    get root_path
    assert_select "#grand-match .grand-match-label", "Le grand match commence\u00a0!"
    assert_select "#grand-match-scores [data-team=stop] .score-missing", "Encore 1 personne"
    assert_select "#grand-match-scores [data-team=stop] .score-value", count: 0
    assert_select "#grand-match-scores [data-team=love] .score-value"
    assert_select "#grand-match-scores [data-team=love] .review-count", "3 avis"

    # Un avis de plus, de la même personne : il manque toujours quelqu'un.
    counted_visit(User.find(Visit.counted.where(team: "stop").pick(:user_id)), restaurants(:bistrot))
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#grand-match-scores [data-team=stop] .score-missing", "1 more person to go"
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
    assert_select "#grand-match a", count: 0
  end

  test "ni rouge, ni vert, ni pourcentage dans la liste, la carte et la fiche" do
    play(restaurants(:bistrot), stop: 3, love: 3)
    [ root_path, restaurant_path(restaurants(:bistrot)) ].each do |path|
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
    get restaurants_path(format: :json)
    response.parsed_body.each { |restaurant| assert_equal %w[advantage label], restaurant["match"].keys }
    assert_no_match(/username|stop\d|accompaniment|enthusiasm/, response.body)
    User.where.not(username: nil).pluck(:username).each { |username| assert_not_includes response.body, username }
  end

  test "restaurant en attente ou refusé : un badge, pas de match" do
    restaurant = restaurants(:en_attente)
    play(restaurant, stop: 3, love: 3)
    sign_in_as users(:alice)
    2.times do
      get restaurant_path(restaurant)
      assert_select "#restaurant-status"
      assert_select ".match", count: 0
      get root_path
      assert_select "#restaurant_#{restaurant.id} .match", count: 0
      get restaurants_path(format: :json)
      assert_nil response.parsed_body.find { |r| r["id"] == restaurant.id }.fetch("match")
      restaurant.reject!
    end
  end

  test "pas de requête par restaurant ni par visite" do
    play(restaurants(:nouveau), stop: 1)
    paths = [ root_path, restaurants_path(format: :json), restaurant_path(restaurants(:nouveau)) ]
    paths.each { |path| get path }
    before = paths.map { |path| queries { get path } }

    5.times { |n| Restaurant.create!(name: "Café #{n}", address: "Ici", latitude: n, longitude: n, moderated: true) }
    Restaurant.published.each { |restaurant| play(restaurant, stop: 2, love: 4) }
    assert_equal before, paths.map { |path| queries { get path } }
  end

  test "sans restaurant, l'état vide est traduit" do
    Restaurant.destroy_all
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#empty-state", text: /No restaurant yet/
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
    assert_select ".match", text: /The match hasn't started/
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

  test "au-delà de dix contenus en attente, l'ajout est refusé avec un message" do
    9.times { users(:alice).restaurants.create!(restaurant_params) }
    sign_in_as users(:alice)
    { "fr" => /10 visites et restaurants en attente/, "en" => /10 visits and restaurants pending/ }.each do |locale, message|
      assert_no_difference -> { Restaurant.count } do
        post restaurants_path, params: { restaurant: restaurant_params }, headers: { "Accept-Language" => locale }
      end
      assert_response :unprocessable_entity
      assert_select "[role=alert] li", message
      assert_select "input[name='restaurant[name]'][value=?]", restaurant_params[:name]
    end
  end

  test "ajout limité à 10 par heure et par personne" do
    with_rate_limit_store do
      sign_in_as users(:alice)
      assert_difference -> { Restaurant.count }, 10 do
        11.times do
          post restaurants_path, params: { restaurant: restaurant_params }
          Restaurant.pending_moderation.each(&:approve!) # sous le plafond d'attente
        end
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

  # Ajoute des visites qui comptent, chacune d'une nouvelle personne. Par défaut, sans
  # accompagnement et avec un soin de 4,44 : 4,78 pour Stop, 1,78 pour Love.
  # Requêtes SQL du bloc, celles servies par le cache de requêtes comprises.
  def capture_queries
    queries = []
    record = ->(*, payload) { queries << payload[:sql] unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record") { yield }
    queries
  end

  def play(restaurant, stop: 0, love: 0, **attributes)
    { "stop" => stop, "love" => love }.each do |team, count|
      count.times { counted_visit(member(team, "#{team}#{User.count}x"), restaurant, enthusiasm: 2, welcome: 1, ending: 1, **attributes) }
    end
  end

  # La liste et la carte ne donnent que le libellé ; la fiche ajoute les notes disponibles.
  def assert_match_everywhere(restaurant, label, scores, locale = "fr")
    headers = { "Accept-Language" => locale }
    get restaurants_path(format: :json), headers: headers
    match = response.parsed_body.find { |r| r["id"] == restaurant.id }.fetch("match")
    assert_equal %w[advantage label], match.keys
    assert_equal label, match["label"]

    get root_path, headers: headers
    assert_select "#restaurant_#{restaurant.id} .match", text: label
    assert_no_match %r{/10}, css_select("#restaurant_#{restaurant.id}").text

    get restaurant_path(restaurant), headers: headers
    assert_select ".match .match-label", label
    shown = css_select("#team-scores li").filter_map do |panel|
      value = panel.at_css(".score-value")&.text
      [ panel["data-team"], value ] if value
    end
    assert_equal scores, shown
  end

  def assert_gauge(restaurant, state, label, pull)
    get restaurant_path(restaurant)
    assert_select ".match .match-label.adv-#{state} svg[aria-hidden=true]"
    assert_select ".match .match-label span", label
    assert_select "svg.scene[aria-hidden=true] g.rope[transform='translate(#{pull} 0)'] [data-rope-pull-value='#{pull}']"
  end

  def queries(&block)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &block)
    count
  end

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
