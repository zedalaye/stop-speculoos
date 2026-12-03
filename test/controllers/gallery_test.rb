require "test_helper"

# La galerie de l'accueil : une vignette par visite publique avec photo.
class GalleryTest < ActionDispatch::IntegrationTest
  EMPTY = "Pas encore de photo ici. Donne le coup d'envoi !".freeze

  setup do
    # Les fixtures n'ont pas de région : celle que l'enregistrement déduit de l'adresse.
    Restaurant.find_each(&:save!)
    @alice, @bob = users(:alice), users(:bob) # Stop, Love
  end

  test "sans photo : l'état vide, avec « Ajouter une visite »" do
    get root_path
    assert_response :success
    assert_select "#galerie h2", "La galerie"
    assert_select "#gallery-empty", text: /Pas encore de photo ici\./
    assert_select "#gallery-empty", text: /Donne le coup d'envoi/
    assert_select "#gallery-empty a.btn[href=?]", sign_up_path, "Ajouter une visite"
    assert_select "#gallery", count: 0
    assert_select "#galerie a[href=?]", restaurants_path, "Tous les restaurants"

    sign_in_as @alice
    get root_path
    assert_select "#gallery-empty a.btn[href=?]", new_visit_path, "Ajouter une visite"
  end

  test "une vignette par visite : sa première photo, le restaurant, la ville, l'équipe ; la plus récente d'abord" do
    old = gallery_visit(@alice, restaurants(:petit_cafe), at: 3.days.ago)
    recent = gallery_visit(@bob, restaurants(:brasserie), at: 1.day.ago)
    photos = [ add_photo_record(recent), add_photo_record(recent) ] # une vignette malgré deux photos

    get root_path
    assert_response :success
    assert_equal [ recent, old ].map { |visit| visit_path(visit) }, css_select("#gallery a.shot").map { |link| link["href"] }
    assert_select "#gallery li", count: 2

    assert_select "#gallery a.shot[href=?]", visit_path(recent) do
      assert_select "img[src=?][loading=lazy][width=20][height=10]", visit_photo_path(recent, recent.ordered_photos.first, :thumb)
      assert_select "strong", "Brasserie du Coin"
      assert_select ".shot-caption", text: /Bordeaux/
      assert_select ".tag", "Love Speculoos"
    end
    assert_select "#gallery a.shot[href=?] .tag", visit_path(old), "Stop Speculoos"
    assert_equal 2, css_select("#gallery img").size
    assert_not_includes response.body, visit_photo_path(recent, photos.last, :thumb)
  end

  test "ni visite non publique, ni sans photo, ni restaurant non publié ; aucun pseudo" do
    shown = gallery_visit(@alice, restaurants(:petit_cafe))
    pending = gallery_visit(@bob, restaurants(:brasserie), moderated: false)
    rejected = gallery_visit(users(:diane), restaurants(:bistrot), moderated: false)
    rejected.reject!
    in_unpublished = gallery_visit(@alice, restaurants(:en_attente))
    without_photo = Visit.create!(user: @bob, restaurant: restaurants(:bistrot), moderated: true, **rated)

    [ nil, @alice, @bob, users(:diane) ].each do |user|
      sign_in_as user if user
      get root_path
      assert_equal [ visit_path(shown) ], css_select("#gallery a.shot").map { |link| link["href"] }, user&.username
      [ pending, rejected, in_unpublished, without_photo ].each { |visit| assert_select "a[href=?]", visit_path(visit), count: 0 }
      assert_not_includes response.body, "Le Pas Encore"
      users.filter_map(&:username).each { |name| assert_not_includes css_select("#galerie").text, name }
      delete sign_out_path if user
    end
  end

  test "une visite remplacée reste dans la galerie" do
    older = gallery_visit(@alice, restaurants(:petit_cafe), at: 2.days.ago)
    newer = gallery_visit(@alice, restaurants(:petit_cafe), at: 1.day.ago)
    assert older.reload.replaced?
    assert_not newer.reload.replaced?

    get root_path
    assert_equal [ newer, older ].map { |visit| visit_path(visit) }, css_select("#gallery a.shot").map { |link| link["href"] }
  end

  test "les filtres : équipe, accompagnement, région, et leurs combinaisons" do
    a = gallery_visit(@alice, restaurants(:petit_cafe), accompaniment: "speculoos", at: 5.days.ago) # Stop, Lyon
    b = gallery_visit(@bob, restaurants(:brasserie), accompaniment: "other", accompaniment_rating: 2, at: 4.days.ago) # Love, Bordeaux
    c = gallery_visit(@alice, restaurants(:bistrot), accompaniment: "nothing", at: 3.days.ago) # Stop, Paris
    d = gallery_visit(@bob, restaurants(:bistrot), accompaniment: "speculoos", at: 2.days.ago) # Love, Paris

    assert_equal [ d, c, b, a ], shown
    assert_equal [ c, a ], shown(team: "stop")
    assert_equal [ d, b ], shown(team: "love")
    assert_equal [ d, a ], shown(served: "speculoos")
    assert_equal [ b ], shown(served: "other")
    assert_equal [ c ], shown(served: "nothing")
    assert_equal [ d, c ], shown(region: "ile-de-france")
    assert_equal [ a ], shown(region: "auvergne-rhone-alpes")
    assert_equal [ a ], shown(team: "stop", served: "speculoos")
    assert_equal [ d ], shown(team: "love", served: "speculoos", region: "ile-de-france")
    assert_equal [], shown(team: "stop", served: "other")
    assert_equal [], shown(region: "bretagne")
    assert_select "#gallery-empty", text: /Pas encore de photo ici\./

    # Valeurs inconnues, ou autres que du texte : ignorées.
    assert_equal [ d, c, b, a ], shown(team: "rouge", served: "tout", region: "narnia", page: "x")
    get root_path, params: { team: [ "stop" ], region: { a: "b" }, served: [ "" ] }
    assert_response :success
    assert_equal [ d, c, b, a ], css_select("#gallery a.shot").map { |link| link["href"] }.map { |href| Visit.find(href[%r{\d+\z}]) }
  end

  test "les filtres se lisent dans l'adresse et le formulaire les montre choisis" do
    gallery_visit(@alice, restaurants(:petit_cafe))
    gallery_visit(@bob, restaurants(:bistrot))

    get root_path, params: { team: "love", served: "nothing", region: "ile-de-france" }
    assert_select "form#gallery-filters[method=get][action=?]", "/#galerie"
    assert_select "#gallery-filters input[type=radio][name=team][value=love][checked]"
    assert_select "#gallery-filters input[type=radio][name=team][checked]", count: 1
    assert_select "#gallery-filters input[type=radio][name=served][value=nothing][checked]"
    assert_select "#gallery-filters select[name=region] option[selected][value=ile-de-france]"
    assert_select "#gallery-filters button[type=submit]", "Filtrer"
    # Les trois choix de chaque question, avec leur libellé ; sans JavaScript, un bouton envoie.
    assert_equal [ "", "stop", "love" ], css_select("#gallery-filters input[name=team]").map { |input| input["value"] }
    assert_equal [ "", "speculoos", "other", "nothing" ], css_select("#gallery-filters input[name=served]").map { |input| input["value"] }
    assert_select "#gallery-filters label", text: /Un speculoos/
    assert_select "#gallery-filters label", text: /Autre chose/
    assert_select "#gallery-filters label", text: /Rien/
    assert_select "#gallery-filters script", count: 0
  end

  test "les régions proposées sont celles qui ont une visite, quel que soit le filtre" do
    gallery_visit(@alice, restaurants(:petit_cafe), accompaniment: "speculoos") # Auvergne-Rhône-Alpes
    gallery_visit(@bob, restaurants(:bistrot)) # Île-de-France
    gallery_visit(@bob, restaurants(:brasserie), moderated: false) # Nouvelle-Aquitaine : pas publique
    Restaurant.where(id: restaurants(:nouveau).id).update_all(region: "bretagne") # sans visite

    [ {}, { team: "stop" }, { region: "ile-de-france" }, { served: "nothing" } ].each do |filters|
      get root_path, params: filters
      assert_equal [ "", "auvergne-rhone-alpes", "ile-de-france" ], css_select("#gallery-filters select[name=region] option").map { |option| option["value"] }, filters.inspect
    end
    get root_path
    assert_select "#gallery-filters select option", text: "Toutes les régions"
    assert_select "#gallery-filters select option", text: "Île-de-France"
  end

  test "pages successives : taille fixe, « Voir plus » qui garde les filtres, sans JavaScript" do
    size = Gallery::PAGE_SIZE
    visits = Array.new(size + 1) { |i| gallery_visit(@alice, new_restaurant(i), at: (i + 1).hours.ago) }
    get root_path
    assert_equal visits.first(size).map { |visit| visit_path(visit) }, css_select("#gallery a.shot").map { |link| link["href"] }
    assert_select "nav[aria-label='Pages de la galerie'] a[rel=next][href=?]", "/?page=2#galerie", "Voir plus"
    assert_select "nav a[rel=prev]", count: 0

    get root_path(page: 2)
    assert_equal [ visit_path(visits.last) ], css_select("#gallery a.shot").map { |link| link["href"] }
    assert_select "nav a[rel=next]", count: 0
    assert_select "nav a[rel=prev][href=?]", "/#galerie", "Photos plus récentes"

    get root_path(page: 1, team: "stop", served: "nothing")
    assert_select "nav a[rel=next]" do |links|
      query = Rack::Utils.parse_query(URI(links.first["href"]).query)
      assert_equal({ "page" => "2", "team" => "stop", "served" => "nothing" }, query)
    end

    # Pages hors limites ou illisibles : jamais une erreur.
    [ "0", "-3", "abc", "99999999999", "3", "1.5" ].each do |page|
      get root_path(page: page)
      assert_response :success, page
    end
    get root_path(page: 3)
    assert_select "#gallery-empty"
    get root_path(page: [ "2" ])
    assert_equal size, css_select("#gallery a.shot").size
  end

  test "un nombre de requêtes constant, quel que soit le nombre de vignettes" do
    gallery_visit(@alice, restaurants(:petit_cafe))
    get root_path
    few = count_queries { get root_path }
    filtered = count_queries { get root_path(team: "stop", region: "auvergne-rhone-alpes", served: "nothing") }

    (Gallery::PAGE_SIZE + 3).times { |i| gallery_visit(i.even? ? @alice : @bob, new_restaurant(i), at: i.minutes.ago).tap { |visit| add_photo_record(visit) } }
    assert_equal few, count_queries { get root_path }
    assert_equal few, count_queries { get root_path(page: 2) }
    assert_equal filtered, count_queries { get root_path(team: "stop", region: "auvergne-rhone-alpes", served: "nothing") }
  end

  test "les vignettes passent par l'accès aux photos, qui ne sert que les visites publiques" do
    require_vips
    visit = Visit.create!(user: @alice, restaurant: restaurants(:petit_cafe), moderated: true, **rated)
    add_photos(visit)
    get root_path
    src = css_select("#gallery img").first["src"]
    assert_match %r{\A/visits/#{visit.id}/photos/\d+/thumb\z}, src
    get src
    assert_response :success
    assert_includes response.headers["Cache-Control"], "public"

    visit.update!(moderated: false)
    get src
    assert_response :not_found
    get root_path
    assert_select "#gallery", count: 0
  end

  test "le bouton « Ajouter une visite » collé en bas sur petit écran, dans la page, avant le pied de page" do
    get root_path
    assert_select "main #sticky-add-visit.sticky.md\\:hidden a.btn[href=?]", sign_up_path, "Ajouter une visite"
    assert_select "#sticky-add-visit ~ *", count: 0 # dernier élément de la page : rien en dessous à cacher

    sign_in_as @alice
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#sticky-add-visit a.btn[href=?][data-turbo=false]", new_visit_path, "Add a visit"
  end

  test "en anglais" do
    gallery_visit(@alice, restaurants(:petit_cafe))
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#galerie h2", "The gallery"
    assert_select "#gallery-filters legend", text: "Team"
    assert_select "#gallery-filters option", text: "Auvergne-Rhône-Alpes"
    assert_select "#gallery-filters option", text: "All regions"
    assert_select "#gallery .tag", "Stop Speculoos"
    assert_select "#galerie a", text: "All restaurants"
    Visit.update_all(moderated: false)
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "#gallery-empty", text: /No photo here yet\. Kick things off!/
  end

  test "la liste et la carte des restaurants ont quitté l'accueil et restent sur /restaurants" do
    get root_path
    assert_select "[data-controller=map]", count: 0
    assert_select "#restaurants-list", count: 0
    get restaurants_path
    assert_response :success
    assert_select "[data-controller=map][data-map-url-value=?]", restaurants_path(format: :json)
    assert_select "#restaurants-list [id^=restaurant_]", count: Restaurant.moderated.count
  end

  private

  # Visite validée qui compte, avec une photo ; en attente avec moderated: false.
  def gallery_visit(user, restaurant, at: nil, **attributes)
    visit = Visit.create!(user: user, restaurant: restaurant, **{ moderated: true }, **rated(**attributes))
    visit.update_columns(created_at: at) if at
    add_photo_record(visit)
    visit
  end

  def new_restaurant(number)
    Restaurant.create!(name: "Resto #{number}", address: "#{number} rue des Arts, 69001 Lyon", latitude: 45.7 + number / 1000.0, longitude: 4.8, moderated: true)
  end

  # Visites montrées sur la page, dans l'ordre.
  def shown(**params)
    get root_path, params: params
    assert_response :success
    css_select("#gallery a.shot").map { |link| Visit.find(link["href"][%r{\d+\z}]) }
  end

  def count_queries(&block)
    count = 0
    record = ->(*, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record", &block)
    count
  end
end
