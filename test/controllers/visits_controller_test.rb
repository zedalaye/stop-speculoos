require "test_helper"

class VisitsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @restaurant = restaurants(:nouveau)
    @approved = visits(:petit_cafe_alice)
    @pending = visits(:petit_cafe_en_attente)
  end

  # Accès

  test "sans connexion, seules les visites validées sont lisibles ; le formulaire sans compte, rien d'autre" do
    get visits_path
    assert_redirected_to sign_in_path
    get new_restaurant_visit_path(@restaurant)
    assert_response :success
    assert_select "#guest-intro"
    get edit_visit_path(@approved)
    assert_redirected_to sign_in_path

    assert_no_difference -> { Visit.count } do
      post restaurant_visits_path(@restaurant), params: { visit: visit_params }
      assert_response :unprocessable_entity
      delete visit_path(@approved)
      assert_redirected_to sign_in_path
    end

    assert_no_changes -> { @approved.reload.attributes } do
      patch visit_path(@approved), params: { visit: visit_params }
      assert_redirected_to sign_in_path
    end

    get visit_path(@approved)
    assert_response :success
    get visit_path(@pending)
    assert_response :not_found
  end

  test "une personne qui n'est pas l'auteur ne peut ni modifier ni supprimer, même admin" do
    [ users(:bob), users(:diane) ].each do |user|
      sign_in_as user
      get edit_visit_path(@approved)
      assert_response :not_found

      assert_no_changes -> { @approved.reload.attributes } do
        patch visit_path(@approved), params: { visit: visit_params }
        assert_response :not_found
      end

      assert_no_difference -> { Visit.count } do
        delete visit_path(@approved)
        assert_response :not_found
      end
      delete sign_out_path
    end
  end

  test "une visite en attente ou refusée n'est visible que de son auteur et des admins" do
    2.times do
      sign_in_as users(:alice)
      get visit_path(@pending)
      assert_response :not_found
      delete sign_out_path

      [ users(:bob), users(:diane) ].each do |user|
        sign_in_as user
        get visit_path(@pending)
        assert_response :success
        delete sign_out_path
      end

      @pending.reject!
    end
  end

  # Consultation

  test "la page d'une visite n'offre que les actions permises" do
    get visit_path(@approved)
    assert_select "#visit_#{@approved.id}", text: /alice/
    assert_select "#visit-status", count: 0
    assert_select "a[href=?]", edit_visit_path(@approved), count: 0
    assert_select "form[action=?]", visit_path(@approved), count: 0
    assert_select "form[action=?]", reject_admin_visit_path(@approved), count: 0

    sign_in_as users(:alice)
    get visit_path(@approved)
    assert_select "#visit-status", "Validée"
    assert_select "a[href=?]", edit_visit_path(@approved)
    assert_select "form[action=?][data-turbo-confirm='Tu confirmes ? Ses points seront retirés à ton équipe.'] input[name=_method][value=delete]", visit_path(@approved)
    assert_select "form[action=?]", reject_admin_visit_path(@approved), count: 0
    delete sign_out_path

    sign_in_as users(:diane)
    get visit_path(@approved)
    assert_select "#visit-status", "Validée"
    assert_select "a[href=?]", edit_visit_path(@approved), count: 0
    assert_select "form[action=?]", reject_admin_visit_path(@approved)
    assert_select "form[action=?]", approve_admin_visit_path(@approved), count: 0
  end

  test "la fiche du restaurant mène à ses visites" do
    get restaurant_path(@approved.restaurant)
    assert_select "#visits-list a[href=?]", visit_path(@approved)
  end

  test "l'index ne montre que mes visites, avec leur état" do
    @pending.reject!
    sign_in_as users(:bob)
    get visits_path
    assert_response :success
    assert_equal users(:bob).visits.map { |visit| "visit_#{visit.id}" }.sort, css_select("#my-visits [id^=visit_]").pluck("id").sort
    assert_select "#my-visits", text: /Refusée/
    assert_select "#my-visits", text: /Validée/
    assert_select "nav a[href=?]", visits_path
  end

  test "l'index sans visite" do
    sign_in_as users(:diane)
    get visits_path
    assert_select "main", text: /pas encore ajouté de visite/
  end

  test "les photos sont affichées en vignettes, qui mènent à la variante moyenne" do
    require_vips
    first, second = add_photos(@approved, 2)
    sign_in_as users(:alice)
    [ visit_path(@approved), visits_path, restaurant_path(@approved.restaurant) ].each do |path|
      get path
      assert_equal [ first, second ].map { |photo| visit_photo_path(@approved, photo, :thumb) }, css_select("#visit_#{@approved.id} img").pluck("src")
      assert_select "a[href=?] img[alt='Photo 1 de la visite'][width='20'][height='10']", visit_photo_path(@approved, first, :medium)
      assert_no_match(%r{/rails/active_storage}, response.body)
    end
    get edit_visit_path(@approved)
    assert_select "#current-photos img", count: 2
  end

  test "les photos des listes sont chargées en une fois" do
    require_vips
    add_photos(@approved)
    sign_in_as users(:alice)
    get visits_path
    paths = [ visits_path, restaurant_path(@approved.restaurant) ]
    before = paths.map { |path| queries { get path } }
    add_photos(@approved, 3)
    add_photos(visits(:petit_cafe_bob), 2)
    assert_equal before, paths.map { |path| queries { get path } }
  end

  # Création

  test "un visage et son libellé par réponse, aucun pour « Je préfère ne pas me prononcer »" do
    sign_in_as users(:alice)
    { "fr" => [ "Moins bien que ce que j'attendais", "Comme je m'y attendais", "Mieux que ce que j'attendais", "Je préfère ne pas me prononcer" ],
      "en" => [ "Worse than I expected", "As I expected", "Better than I expected", "I'd rather not say" ] }.each do |locale, texts|
      get new_restaurant_visit_path(@restaurant), headers: { "Accept-Language" => locale }
      Scoring::QUESTIONS.each do |id|
        labels = css_select("fieldset##{id} label")
        assert_equal [ "😕 #{texts[0]}", "🙂 #{texts[1]}", "🤩 #{texts[2]}", texts[3] ], labels.map { |label| label.text.squish }
        assert_equal 3, css_select("fieldset##{id} label span[aria-hidden=true]").size
      end
      assert_select "#accompaniment-rating", count: 0
      assert_select "fieldset#accompaniment span[aria-hidden]", count: 0
    end
  end

  test "sous la photo, le mot aux grincheux, à la création comme à la modification" do
    sign_in_as users(:alice)
    get new_restaurant_visit_path(@restaurant)
    assert_select "#photos-help ~ #grumps-photo", "Pas de tasse, pas de match !"
    get edit_visit_path(visits(:petit_cafe_alice)), headers: { "Accept-Language" => "en" }
    assert_select "#grumps-photo", "No cup, no match!"
  end

  test "le formulaire dit pour quelle équipe on note : l'actuelle, ou celle de la visite" do
    sign_in_as users(:alice)
    users(:alice).update_columns(team: "love")
    get new_restaurant_visit_path(@restaurant)
    assert_select "#visit-team.adv-love svg[aria-hidden=true] ~ span", "Tu notes pour l'équipe Love Speculoos."
    get new_restaurant_visit_path(@restaurant), headers: { "Accept-Language" => "en" }
    assert_select "#visit-team", "You are rating for team Love Speculoos."

    # La visite garde l'équipe qu'avait son auteur à la création.
    Visit.where(id: @approved.id).update_all(team: "stop")
    get edit_visit_path(@approved)
    assert_select "#visit-team.adv-stop", "Tu notes pour l'équipe Stop Speculoos."

    Visit.where(id: @approved.id).update_all(team: nil)
    get edit_visit_path(@approved)
    assert_select "#visit-team", count: 0
  end

  test "le formulaire ne présélectionne que « Je préfère ne pas me prononcer », demande une photo, jamais l'état" do
    sign_in_as users(:alice)
    get new_restaurant_visit_path(@restaurant)
    assert_response :success
    assert_select "form[action=?]", restaurant_visits_path(@restaurant) do
      assert_select "fieldset#accompaniment legend", "Qu'est-ce qui accompagnait ta boisson chaude ?"
      assert_select "input[type=radio][name='visit[accompaniment]'][required]", count: 3
      assert_select "[name='visit[accompaniment_rating]'], [name='visit[rights_waived]'], #guest-team", count: 0
      assert_select "legend", "Photo de ta boisson chaude (obligatoire)"
      assert_select "#photos-help", /Montre la tasse et ce qui l'accompagne\./
      Scoring::QUESTIONS.each do |question|
        assert_select "fieldset##{question} legend"
        assert_select "#review fieldset##{question} label input[type=radio][name='visit[#{question}]']:not([required])", count: 4
        assert_select "fieldset##{question} input[value=''][checked]", count: 1
      end
      assert_select "input[type=radio][checked]", count: Scoring::QUESTIONS.size
      assert_select "form", text: /Parle de l'expérience, sans nommer ni viser quelqu'un de l'équipe\./
      assert_select "textarea[name='visit[comment]']"
      # Appareil photo (une photo, téléphone seulement) et galerie, sous le même nom.
      assert_select "input[type=file][name='visit[new_photos][]'][accept='image/jpeg,image/png,image/webp'][aria-describedby=photos-help]", count: 2
      assert_select "label.pointer-coarse\\:block", text: /Prendre ma tasse en photo/ do
        assert_select "input#visit_new_photos_camera[capture=environment]:not([multiple]):not([required])"
      end
      assert_select "label", text: /Choisir une photo\s*Choisir dans la galerie/ do
        assert_select "input#visit_new_photos[multiple][required]:not([capture])"
      end
      assert_select "input[type=file][data-direct-upload-url]", count: 0
      assert_select "input[type=file][required]", count: 1
      assert_select "[data-photo-input-max-pixels-jpeg-value='65000000'][data-photo-input-pixels-message-value*='mégapixels']"
      assert_select "#current-photos", count: 0
      assert_select "[name='visit[moderated]'], [name='visit[user_id]']", count: 0
    end
  end

  test "création : visite de la personne connectée, en attente de modération" do
    sign_in_as users(:alice)
    assert_difference -> { users(:alice).visits.where(restaurant: @restaurant).count } do
      post restaurant_visits_path(@restaurant), params: { visit: new_visit_params }
    end

    visit = users(:alice).visits.recent.first
    assert_redirected_to visit_path(visit)
    assert_equal :pending, visit.status
    assert_equal [ "nothing", "stop", 2, nil, 2 ], visit.values_at(:accompaniment, :team, :enthusiasm, :atmosphere, :answer_scale)
    assert_equal Visit.today, visit.visited_on
    assert_equal "Un carré de chocolat", visit.comment

    follow_redirect!
    assert_select "#visit-status", "En attente de modération"
  end

  test "création : une visite par restaurant et par jour, un message clair ; un autre jour ou ailleurs, oui" do
    sign_in_as users(:alice)
    assert_difference -> { users(:alice).visits.where(restaurant: @restaurant).count }, 1 do
      2.times { post restaurant_visits_path(@restaurant), params: { visit: new_visit_params } }
    end
    today = users(:alice).visits.where(restaurant: @restaurant).sole
    assert_response :unprocessable_entity
    assert_select "[role=alert] li", "Tu as déjà ajouté une visite ici aujourd'hui : une seule compte par jour et par restaurant. Modifie plutôt celle-là, depuis «\u00a0Mes visites\u00a0»."
    assert_select "textarea[name='visit[comment]']", "Un carré de chocolat"

    # Le formulaire le dit dès l'ouverture, avec un lien vers la visite du jour.
    get new_restaurant_visit_path(@restaurant)
    assert_select "#visited-today", text: /Une seule compte par jour et par restaurant/
    assert_select "#visited-today a[href=?]", edit_visit_path(today), "Modifier ma visite du jour"
    get new_restaurant_visit_path(restaurants(:brasserie))
    assert_select "#visited-today", count: 0

    assert_difference("Visit.count") { post restaurant_visits_path(restaurants(:brasserie)), params: { visit: new_visit_params } }
    travel 1.day do
      assert_difference("Visit.count") { post restaurant_visits_path(@restaurant), params: { visit: new_visit_params } }
      assert_equal Visit.today, users(:alice).visits.order(:id).last.visited_on
    end
  end

  test "création avec des photos" do
    require_vips
    sign_in_as users(:alice)
    post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: [ upload, upload(phone_jpeg, "a.jpg") ]) }

    visit = users(:alice).visits.recent.first
    assert_redirected_to visit_path(visit)
    assert_equal :pending, visit.status
    assert_equal 2, visit.photos.count
    visit.photos.each { |photo| assert_equal "image/webp", photo.content_type }
  end

  test "formulaire : réduction dans le navigateur en plus, mais envoi classique sans JavaScript" do
    sign_in_as users(:alice)
    get new_restaurant_visit_path(@restaurant)

    assert_select "form[enctype='multipart/form-data'] input[type=file][name='visit[new_photos][]']"
    assert_select "#photos-help", /15 Mo chacune/
    assert_select "[data-controller=photo-input][data-photo-input-max-bytes-value='#{15.megabytes}'][data-photo-input-max-side-value='2048'][data-photo-input-quality-value='0.8']"
    assert_select "[data-photo-input-size-message-value*='{size}'][data-photo-input-size-message-value*='{limit}']"
  end

  test "création sans JavaScript : une photo de 8 Mo passe, une de 16 Mo est refusée avec sa taille" do
    require_vips
    sign_in_as users(:alice)
    noise = Vips::Image.gaussnoise(2400, 1800, seed: 3).cast(:uchar)
    heavy = noise.bandjoin([ noise.rot180, noise ]).copy(interpretation: :srgb).write_to_buffer(".png")
    assert_operator heavy.bytesize, :>, 8.megabytes

    assert_difference "Visit.count" do
      post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: [ upload(heavy) ]) }
    end

    too_heavy = heavy + "\0" * (16.megabytes - heavy.bytesize)
    assert_no_difference [ "Visit.count", "ActiveStorage::Blob.count" ] do
      post restaurant_visits_path(restaurants(:brasserie)), params: { visit: visit_params.merge(new_photos: [ upload(too_heavy) ]) }
    end
    assert_response :unprocessable_entity
    assert_select "[role=alert] li", /faire 15 Mo au plus chacune : l'une d'elles en fait 16\. Choisis-en une plus légère/
  end

  test "création : 5 photos au plus, rien n'est enregistré au-delà" do
    require_vips
    sign_in_as users(:alice)
    assert_no_difference [ "Visit.count", "ActiveStorage::Blob.count" ] do
      post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: Array.new(6) { upload }) }
    end
    assert_response :unprocessable_entity
    assert_select "[role=alert] li", "Photos sont limitées à 5"
    assert_select "textarea[name='visit[comment]']", "Un carré de chocolat"

    assert_difference "Visit.count" do
      post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: Array.new(5) { upload }) }
    end
  end

  test "création : photo refusée, ni visite ni fichier, saisie réaffichée" do
    require_vips
    sign_in_as users(:alice)
    assert_no_difference [ "Visit.count", "ActiveStorage::Blob.count" ] do
      post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: [ upload, fixture_file_upload("notes.txt", "image/png") ]) }
    end
    assert_response :unprocessable_entity
    assert_select "[role=alert] li", /JPEG, PNG ou WebP/
    assert_select "textarea[name='visit[comment]']", "Un carré de chocolat"
    assert_select "form", text: /choisis-les à nouveau/
  end

  test "création et modification : une photo déjà utilisée est refusée clairement, dans les deux langues" do
    require_vips
    bytes = different_image
    sign_in_as users(:alice)
    post restaurant_visits_path(restaurants(:brasserie)), params: { visit: visit_params.merge(new_photos: [ upload(bytes) ]) }
    existing = users(:alice).visits.recent.first
    assert_redirected_to visit_path(existing)

    { "fr" => [ /déjà mise dans une autre de tes visites/, /deux fois la même image/ ], "en" => [ /already used in another of your visits/, /the same image twice/ ] }.each do |locale, messages|
      [ [ upload(bytes) ], Array.new(2) { upload(image.write_to_buffer(".png")) } ].zip(messages).each do |photos, message|
        assert_no_difference "Visit.count" do
          post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: photos) }, headers: { "Accept-Language" => locale }
        end
        assert_response :unprocessable_entity
        assert_select "[role=alert] li", message
        patch visit_path(@approved), params: { visit: unchanged.merge(new_photos: photos.each(&:rewind)) }, headers: { "Accept-Language" => locale }
        assert_response :unprocessable_entity
        assert_select "[role=alert] li", message
      end
    end
  end

  test "création : la photo d'un autre compte ne change rien à la réponse" do
    require_vips
    bytes = different_image
    sign_in_as users(:bob)
    post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: [ upload(bytes) ]) }
    delete sign_out_path

    sign_in_as users(:alice)
    pages = [ bytes, different_image ].map do |photo|
      users(:alice).visits.where(restaurant: @restaurant).destroy_all # une visite par jour
      post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: [ upload(photo) ]) }
      visit = users(:alice).visits.order(:id).last
      assert_redirected_to visit_path(visit)
      follow_redirect!
      css_select("main").to_html.gsub(%r{(visits/|visit_|photos/)\d+}, '\1')
    end
    assert_equal(*pages)
  end

  test "création : une photo HEIC est refusée avec une explication" do
    require_vips
    sign_in_as users(:alice)
    heic = "\0\0\0\x18ftypheic\0\0\0\0mif1heic"
    { "fr" => /au format HEIC.*« Le plus compatible »/, "en" => /in HEIC format.*"Most Compatible"/ }.each do |locale, message|
      assert_no_difference "Visit.count" do
        post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: [ upload(heic, "IMG_1.HEIC", "image/heic") ]) }, headers: { "Accept-Language" => locale }
      end
      assert_select "[role=alert] li", message
    end
  end

  test "création : visite invalide, les photos ne sont même pas stockées" do
    require_vips
    sign_in_as users(:alice)
    assert_no_difference [ "Visit.count", "ActiveStorage::Blob.count" ] do
      post restaurant_visits_path(@restaurant), params: { visit: { comment: "x", new_photos: [ upload ] } }
    end
    assert_response :unprocessable_entity
  end

  test "sans libvips ou sans stockage : la visite est refusée clairement, le reste marche" do
    sign_in_as users(:alice)
    without_vips do
      post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: [ fixture_file_upload("cafe.png", "image/png") ]) }
      assert_response :unprocessable_entity
      assert_select "[role=alert] li", "Photos ne peuvent pas être vérifiées pour le moment"
      get restaurant_path(@restaurant)
      assert_response :success
    end

    require_vips
    with_method(ActiveStorage::Service::DiskService, :upload, ->(*, **) { raise ActiveStorage::Error, "panne" }) do
      assert_no_difference("Visit.count") do
        post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: [ upload ]) }
      end
      assert_select "[role=alert] li", "Photos ne peuvent pas être enregistrées pour le moment"
    end
  end

  test "création : un identifiant de blob, un texte ou une structure ne sont pas une photo" do
    require_vips
    blob = ActiveStorage::Blob.create_and_upload!(io: file_fixture("cafe.png").open, filename: "cafe.png")
    sign_in_as users(:alice)
    [ [ blob.signed_id ], blob.signed_id, [ "" ], { a: "b" }, [ { io: "x", filename: "y" } ] ].each do |new_photos|
      assert_no_difference "Visit.count" do
        post restaurant_visits_path(@restaurant), params: { visit: visit_params.merge(new_photos: new_photos) }
      end
      assert_select "[role=alert] li", "Ajoute au moins une photo de ta boisson."
    end
  ensure
    blob&.purge
  end

  test "création : état, auteur, restaurant et photos des paramètres sont ignorés" do
    require_vips
    sign_in_as users(:alice)
    assert_difference -> { Visit.count } do
      post restaurant_visits_path(@restaurant), params: { visit: new_visit_params.merge(forbidden_params) }
    end

    visit = Visit.order(:id).last
    assert_equal users(:alice), visit.user
    assert_equal @restaurant, visit.restaurant
    assert_equal :pending, visit.status
    assert_equal 1, visit.photos.count
  end

  test "création invalide : formulaire réaffiché en français et en anglais" do
    sign_in_as users(:alice)
    { "fr" => [ "Choisis ce qui accompagnait ta boisson.", "Commentaire est trop long (maximum 1000 caractères)", "Ajoute au moins une photo de ta boisson." ],
      "en" => [ "Choose what came with your drink.", "Comment is too long (maximum is 1000 characters)", "Add at least one photo of your drink." ] }.each do |locale, messages|
      assert_no_difference -> { Visit.count } do
        post restaurant_visits_path(@restaurant), params: { visit: { comment: "a" * 1001 } }, headers: { "Accept-Language" => locale }
      end
      assert_response :unprocessable_entity
      assert_equal messages, css_select("[role=alert] li").map(&:text)
      assert_no_match(/translation[ _]missing/i, response.body)
    end
  end

  test "création sans photo : refus, saisie conservée ; les questions sont facultatives" do
    sign_in_as users(:alice)
    { visit_params => "Ajoute au moins une photo de ta boisson.",
      visit_params.merge(welcome: "", accompaniment: "other") => "Ajoute au moins une photo de ta boisson." }.each do |params, message|
      assert_no_difference("Visit.count") { post restaurant_visits_path(@restaurant), params: { visit: params } }
      assert_response :unprocessable_entity
      assert_includes css_select("[role=alert] li").map(&:text), message
      assert_select "input[name='visit[accompaniment]'][value=#{params[:accompaniment]}][checked]"
      assert_select "input[name='visit[enthusiasm]'][value='2'][checked]"
      assert_select "input[name='visit[atmosphere]'][value=''][checked]"
      assert_select "textarea", "Un carré de chocolat"
      assert_select "form", text: /choisis-les à nouveau/
    end
  end

  test "un compte sans équipe la choisit avant sa visite, puis revient au formulaire" do
    users(:alice).update_columns(team: nil, team_chosen_at: nil)
    sign_in_as users(:alice)
    path = new_restaurant_visit_path(@restaurant)
    get path
    assert_redirected_to account_path
    assert_equal "Choisis ton équipe avant d'ajouter une visite.", flash[:alert]
    assert_no_difference("Visit.count") { post restaurant_visits_path(@restaurant), params: { visit: visit_params } }
    assert_redirected_to account_path

    patch team_path, params: { user: { team: "love" } }
    assert_redirected_to path
    follow_redirect!
    assert_select "form[action=?]", restaurant_visits_path(@restaurant)
  end

  test "création sans paramètres ou dans un restaurant inconnu" do
    sign_in_as users(:alice)
    assert_no_difference -> { Visit.count } do
      post restaurant_visits_path(@restaurant)
      assert_response :bad_request
      post restaurant_visits_path(restaurant_id: 0), params: { visit: new_visit_params }
      assert_response :not_found
    end
  end

  test "visite d'un restaurant en attente : seulement pour son auteur et les admins" do
    restaurant = restaurants(:en_attente)
    sign_in_as users(:bob)
    get new_restaurant_visit_path(restaurant)
    assert_response :not_found
    assert_no_difference -> { Visit.count } do
      post restaurant_visits_path(restaurant), params: { visit: new_visit_params }
    end
    assert_response :not_found
    delete sign_out_path

    sign_in_as users(:alice)
    assert_difference -> { restaurant.visits.count } do
      post restaurant_visits_path(restaurant), params: { visit: new_visit_params }
    end
  end

  test "pas de nouvelle visite dans un restaurant refusé, même pour son auteur" do
    restaurant = restaurants(:en_attente)
    restaurant.reject!
    sign_in_as users(:alice)
    assert_no_difference -> { Visit.count } do
      post restaurant_visits_path(restaurant), params: { visit: new_visit_params }
    end
    assert_response :not_found
    get restaurant_path(restaurant)
    assert_select "a[href=?]", new_restaurant_visit_path(restaurant), count: 0
  end

  test "création limitée à 10 par heure et par personne" do
    restaurants(:en_attente).approve! # dix contenus en attente au plus
    spots = Array.new(12) { |n| Restaurant.create!(name: "Halte #{n}", address: "#{n} rue Neuve", latitude: 1, longitude: 1, moderated: true) }
    with_rate_limit_store do
      freeze_time do
        sign_in_as users(:alice)
        assert_difference -> { users(:alice).visits.count }, 10 do
          spots.first(11).each { |spot| post restaurant_visits_path(spot), params: { visit: new_visit_params } } # une par restaurant et par jour
        end
        assert_response :too_many_requests
        assert_select "textarea[name='visit[comment]']", "Un carré de chocolat"
        assert_select "[role=alert]", /trop de visites/
        delete sign_out_path

        sign_in_as users(:bob)
        assert_difference -> { users(:bob).visits.count } do
          post restaurant_visits_path(@restaurant), params: { visit: new_visit_params }
        end
        delete sign_out_path
      end

      travel 61.minutes do
        users(:alice).visits.pending_moderation.each(&:approve!)
        sign_in_as users(:alice)
        assert_difference -> { users(:alice).visits.count } do
          post restaurant_visits_path(spots.last), params: { visit: new_visit_params }
        end
      end
    end
  end

  # Modification

  test "l'auteur modifie sa visite validée, qui retourne en modération" do
    add_photo_record(@approved)
    sign_in_as users(:alice)
    get edit_visit_path(@approved)
    assert_response :success
    assert_select "form[action=?]", visit_path(@approved) do
      assert_select "input[name='visit[accompaniment]'][value=other][checked]"
      assert_select "input[type=file][name='visit[new_photos][]']:not([required])", count: 2
    end

    patch visit_path(@approved), params: { visit: visit_params.merge(accompaniment: "speculoos", comment: "Le speculoos est revenu") }
    assert_redirected_to visit_path(@approved)
    @approved.reload
    assert_equal :pending, @approved.status
    assert @approved.accompaniment_speculoos?
    assert_equal "Le speculoos est revenu", @approved.comment

    get restaurant_path(@approved.restaurant)
    assert_select "#visit_#{@approved.id}", count: 0
  end

  test "enregistrer sans rien changer garde l'état de la visite" do
    add_photo_record(@approved)
    sign_in_as users(:alice)
    patch visit_path(@approved), params: { visit: unchanged }
    assert_redirected_to visit_path(@approved)
    assert_equal :approved, @approved.reload.status
  end

  test "l'auteur corrige sa visite refusée, qui revient dans la file" do
    add_photo_record(@pending)
    @pending.reject!
    sign_in_as users(:bob)
    patch visit_path(@pending), params: { visit: { comment: "Corrigé" } }
    assert_includes Visit.pending_moderation, @pending.reload
  end

  test "ajouter une photo garde les autres et renvoie la visite en modération" do
    require_vips
    existing = add_photos(@approved, 2)
    sign_in_as users(:alice)
    get edit_visit_path(@approved)
    existing.each { |photo| assert_select "#current-photos input[type=checkbox][value=?]:not([checked])", photo.id.to_s }

    patch visit_path(@approved), params: { visit: unchanged.merge(new_photos: [ upload ]) }
    assert_redirected_to visit_path(@approved)
    assert_equal :pending, @approved.reload.status
    assert_equal existing.map(&:id), @approved.ordered_photos.map(&:id).first(2)
    assert_equal 3, @approved.photos.count
  end

  test "retirer une photo garde les autres et renvoie la visite en modération" do
    require_vips
    removed, kept = add_photos(@approved, 2)
    sign_in_as users(:alice)
    patch visit_path(@approved), params: { visit: unchanged.merge(removed_photo_ids: [ removed.id ]) }
    assert_equal [ kept ], @approved.reload.ordered_photos
    assert_equal :pending, @approved.status

    @approved.approve!
    patch visit_path(@approved), params: { visit: unchanged.merge(comment: "Sans photo", removed_photo_ids: [ kept.id ]) }
    assert_response :unprocessable_entity
    assert_select "[role=alert] li", "Ajoute au moins une photo de ta boisson."
    assert_select "textarea", "Sans photo"
    assert_select "#current-photos input[checked]", count: 1
    assert_equal [ kept ], @approved.reload.ordered_photos
    assert_equal :approved, @approved.status
  end

  test "remplacer la seule photo dans le même envoi" do
    require_vips
    photo = add_photos(@approved).sole
    sign_in_as users(:alice)
    patch visit_path(@approved), params: { visit: unchanged.merge(new_photos: [ upload ], removed_photo_ids: [ photo.id ]) }
    assert_redirected_to visit_path(@approved)
    assert_not_equal photo, @approved.reload.ordered_photos.sole
    assert_equal :pending, @approved.status
  end

  test "une ancienne visite sans photo se modifie en ajoutant une photo" do
    require_vips
    sign_in_as users(:alice)
    get edit_visit_path(@approved)
    assert_select "input[type=file][required]"
    patch visit_path(@approved), params: { visit: unchanged }
    assert_response :unprocessable_entity
    assert_select "[role=alert] li", "Ajoute au moins une photo de ta boisson."

    patch visit_path(@approved), params: { visit: unchanged.merge(new_photos: [ upload ]) }
    assert_redirected_to visit_path(@approved)
    assert_equal :pending, @approved.reload.status
  end

  test "remplacer une photo quand il y en a déjà 5" do
    require_vips
    photos = add_photos(@approved, 5)
    sign_in_as users(:alice)
    patch visit_path(@approved), params: { visit: unchanged.merge(comment: "Nouveau", new_photos: [ upload ]) }
    assert_response :unprocessable_entity
    assert_select "[role=alert] li", "Photos sont limitées à 5"
    assert_select "textarea", "Nouveau"
    assert_select "#current-photos input[type=checkbox]", count: 5
    assert_equal :approved, @approved.reload.status

    patch visit_path(@approved), params: { visit: unchanged.merge(new_photos: [ upload ], removed_photo_ids: [ photos.first.id ]) }
    assert_redirected_to visit_path(@approved)
    assert_equal 5, @approved.reload.photos.count
    assert_not_includes @approved.ordered_photos, photos.first
  end

  test "on ne retire que les photos de sa visite" do
    require_vips
    foreign = add_photos(visits(:petit_cafe_bob)).sole
    own = add_photos(@approved).sole
    sign_in_as users(:alice)
    [ [ foreign.id ], [ "0" ], "x", { a: "b" } ].each do |ids|
      patch visit_path(@approved), params: { visit: unchanged.merge(removed_photo_ids: ids) }
      assert_redirected_to visit_path(@approved)
    end
    assert_equal :approved, @approved.reload.status
    assert_equal [ own ], @approved.ordered_photos
    assert_equal [ foreign ], visits(:petit_cafe_bob).ordered_photos
  end

  test "changer les photos périme la décision d'un admin déjà affichée" do
    require_vips
    photo, _kept = add_photos(@pending, 2)
    [ { new_photos: [ upload ] }, { removed_photo_ids: [ photo.id ] } ].each do |change|
      seen = @pending.reload.review_version
      sign_in_as users(:bob)
      patch visit_path(@pending), params: { visit: { accompaniment: "speculoos" }.merge(change) }
      delete sign_out_path
      sign_in_as users(:diane)
      patch approve_admin_visit_path(@pending), params: { version: seen }
      assert_equal :pending, @pending.reload.status
      delete sign_out_path
    end
  end

  test "20 modifications par heure et par personne" do
    add_photo_record(@approved)
    with_rate_limit_store do
      freeze_time do
        sign_in_as users(:alice)
        20.times { |n| patch visit_path(@approved), params: { visit: unchanged.merge(comment: "n° #{n}") } }
        assert_redirected_to visit_path(@approved)
        patch visit_path(@approved), params: { visit: unchanged.merge(comment: "de trop") }
        assert_response :too_many_requests
        assert_select "textarea", "de trop"
        assert_equal "n° 19", @approved.reload.comment
        post restaurant_visits_path(@restaurant), params: { visit: new_visit_params }
        assert_response :see_other
      end
    end
  end

  test "modification : état, auteur, restaurant et photos des paramètres sont ignorés" do
    photo = add_photo_record(@pending)
    sign_in_as users(:bob)
    assert_no_difference -> { ActiveStorage::Blob.count } do
      patch visit_path(@pending), params: { visit: visit_params.merge(forbidden_params(user: users(:alice))) }
    end
    @pending.reload
    assert_equal "Un carré de chocolat", @pending.comment
    assert_equal users(:bob), @pending.user
    assert_equal restaurants(:petit_cafe), @pending.restaurant
    assert_equal :pending, @pending.status
    assert_equal [ photo ], @pending.ordered_photos
  end

  test "modification invalide : formulaire réaffiché, visite inchangée" do
    sign_in_as users(:alice)
    assert_no_changes -> { @approved.reload.attributes } do
      patch visit_path(@approved), params: { visit: { accompaniment: "", comment: "x" } }
    end
    assert_response :unprocessable_entity
    assert_select "form[action=?] [role=alert]", visit_path(@approved)
  end

  # Suppression

  test "l'auteur supprime sa visite" do
    sign_in_as users(:alice)
    assert_difference -> { users(:alice).visits.count }, -1 do
      delete visit_path(@approved)
    end
    assert_redirected_to visits_path
    assert_not Visit.exists?(@approved.id)
  end

  test "les écrans sont traduits en anglais" do
    sign_in_as users(:alice)
    [ visits_path, visit_path(@approved), edit_visit_path(@approved), new_restaurant_visit_path(@restaurant) ].each do |path|
      get path, headers: { "Accept-Language" => "en" }
      assert_response :success
      assert_no_match(/translation[ _]missing/i, response.body)
    end
    get visits_path, headers: { "Accept-Language" => "en" }
    assert_select "h1", "My visits"
  end

  private

  def visit_params
    rated(comment: "Un carré de chocolat")
  end

  # Avec sa photo, obligatoire.
  def new_visit_params
    require_vips
    visit_params.merge(new_photos: [ upload ])
  end

  def queries(&block)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &block)
    count
  end

  def unchanged
    { accompaniment: @approved.accompaniment, comment: @approved.comment }
  end

  def forbidden_params(user: users(:bob))
    {
      moderated: true, rejected_at: Time.current, user_id: user.id, restaurant_id: restaurants(:bistrot).id,
      team: "love", photos: [ fixture_file_upload("cafe.png", "image/png") ]
    }
  end
end
