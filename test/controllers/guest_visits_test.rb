require "test_helper"

# Visite sans compte : un restaurant publié, une équipe choisie, une photo, la case de cession.
class GuestVisitsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup { @restaurant = restaurants(:bistrot) }

  test "le formulaire sans compte : l'équipe à choisir, une photo, la case de cession, rien de personnel" do
    get new_restaurant_visit_path(@restaurant)
    assert_response :success
    assert_select "#guest-intro", text: /Visite sans compte : une fois ta photo acceptée, 1 point pour l'équipe de ton choix\./
    assert_select "#guest-intro", text: /Avec un compte, elle rapporterait jusqu'à 9 points, plus 10 de bienvenue\./
    assert_select "form[action=?]", restaurant_visits_path(@restaurant) do
      assert_select "#guest-team input[type=radio][name='visit[team]'][required]", count: 2
      assert_select "#rights-waiver input[type=checkbox][name='visit[rights_waived]'][value='1'][required]"
      assert_select "#rights-waiver input[type=hidden][name='visit[rights_waived]']", count: 0
      assert_select "#rights-waiver", text: /Je cède cette photo et mon avis à «\u00a0Un p’tit café\u00a0\?\u00a0» : je ne pourrai plus les modifier ni les supprimer\./
      assert_select "#rights-waiver", text: /sans personne dessus/
      assert_select "input#visit_new_photos[multiple]", count: 0
      assert_select "[data-photo-input-max-count-value='1']"
      assert_select "#review", text: /ton avis ne rapporte pas de point et n'entre pas dans l'avis moyen/
      assert_select "input[type=email], input[name*=name], input[name*=user]", count: 0
    end
    assert_select "#visit-team, #visited-today", count: 0
    assert_no_match(/translation[ _]missing/i, response.body)

    get new_restaurant_visit_path(@restaurant), headers: { "Accept-Language" => "en" }
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "envoi : en attente, sans compte ; merci et invitation à s'inscrire ; 1 point une fois acceptée" do
    require_vips
    assert_difference -> { Visit.guest.count } do
      post restaurant_visits_path(@restaurant), params: { visit: guest_params(team: "stop", accompaniment: "other", comment: "a" * 40, enthusiasm: 2, welcome: 2, ending: 2) }
    end
    assert_redirected_to visit_thanks_path(restaurant_id: @restaurant.id)
    follow_redirect!
    assert_select "h1", "Merci pour ta tasse\u00a0!"
    assert_select "#sign-up-invite", "Inscris-toi : ta prochaine visite rapportera jusqu'à 9 points, plus 10 de bienvenue."
    assert_select "main a[href=?]", sign_up_path
    assert_select "main a[href=?]", restaurant_path(@restaurant)

    visit = Visit.guest.sole
    assert_equal [ nil, "stop", false, "other", 2 ], visit.values_at(:user_id, :team, :moderated, :accompaniment, :answer_scale)
    assert_equal 1, visit.photos.count
    before = Scoreboard.global.total("stop")
    visit.approve!
    assert_equal before + 1, Scoreboard.global.total("stop")
    assert_equal 1, visit.points
  end

  test "la case de cession est obligatoire, vérifiée par le serveur ; l'équipe aussi" do
    require_vips
    { { rights_waived: nil } => "Coche la case pour céder ta photo et ton avis : sans compte, c'est obligatoire.",
      { rights_waived: "0" } => "Coche la case pour céder ta photo et ton avis : sans compte, c'est obligatoire.",
      { team: nil } => "Choisis l'équipe de ta visite.",
      { team: "jaune" } => "Choisis l'équipe de ta visite." }.each do |change, message|
      assert_no_difference [ "Visit.count", "ActiveStorage::Blob.count" ] do
        perform_enqueued_jobs(only: [ PurgePhotoJob, ActiveStorage::PurgeJob ]) do
          post restaurant_visits_path(@restaurant), params: { visit: guest_params(**change).compact }
        end
      end
      assert_response :unprocessable_entity
      assert_includes css_select("[role=alert] li").map(&:text), message
      assert_select "#rights-waiver input[type=checkbox]"
    end
  end

  test "ni compte, ni état, ni restaurant ne se choisissent par le formulaire" do
    require_vips
    post restaurant_visits_path(@restaurant), params: { visit: guest_params.merge(user_id: users(:alice).id, moderated: true, restaurant_id: restaurants(:nouveau).id) }
    visit = Visit.order(:id).last
    assert_equal [ nil, false, @restaurant.id ], visit.values_at(:user_id, :moderated, :restaurant_id)
  end

  test "seulement dans un restaurant publié ; un restaurant nouveau demande un compte" do
    require_vips
    pending = restaurants(:en_attente)
    get new_restaurant_visit_path(pending)
    assert_response :not_found
    assert_no_difference "Visit.count" do
      post restaurant_visits_path(pending), params: { visit: guest_params }
      assert_response :not_found
      post visits_path, params: { restaurant: { name: "Chez moi", address: "1 rue Neuve", latitude: 1, longitude: 1 }, visit: guest_params }
      assert_redirected_to sign_in_path
    end
  end

  test "une seule photo" do
    require_vips
    assert_no_difference "Visit.count" do
      post restaurant_visits_path(@restaurant), params: { visit: guest_params.merge(new_photos: [ upload, upload ]) }
    end
    assert_response :unprocessable_entity
    assert_select "[role=alert] li", "Photos sont limitées à une seule"
  end

  test "sans le jeton du formulaire, rien n'est enregistré" do
    require_vips
    ActionController::Base.allow_forgery_protection = true
    assert_no_difference "Visit.count" do
      post restaurant_visits_path(@restaurant), params: { visit: guest_params }
    end
    assert_response :unprocessable_entity
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  test "limites par connexion : 3 visites par heure, une par restaurant et par jour ; une autre connexion n'est pas bloquée" do
    require_vips
    spots = Array.new(4) { |n| Restaurant.create!(name: "Halte #{n}", address: "#{n} rue Neuve", latitude: 1, longitude: 1, moderated: true) }
    keys = with_recorded_store do
      freeze_time do
        assert_difference("Visit.guest.count") { post restaurant_visits_path(spots[0]), params: { visit: guest_params }, headers: network(1) }

        # Le même restaurant le même jour : refusé, sans rien enregistrer.
        assert_no_difference("Visit.count") { post restaurant_visits_path(spots[0]), params: { visit: guest_params }, headers: network(1) }
        assert_response :too_many_requests
        assert_select "[role=alert]", "Une visite sans compte par restaurant et par jour depuis ta connexion : reviens demain, ou inscris-toi\u00a0!"
        assert_select "#rights-waiver input[type=checkbox]"

        # Un envoi refusé par le formulaire rend sa place.
        post restaurant_visits_path(spots[1]), params: { visit: guest_params(rights_waived: nil).compact }, headers: network(1)
        assert_response :unprocessable_entity
        assert_difference("Visit.guest.count", 2) do
          [ spots[1], spots[2] ].each { |spot| post restaurant_visits_path(spot), params: { visit: guest_params }, headers: network(1) }
        end

        # Trois dans l'heure : la quatrième attend.
        assert_no_difference("Visit.count") { post restaurant_visits_path(spots[3]), params: { visit: guest_params }, headers: network(1) }
        assert_response :too_many_requests
        assert_select "[role=alert]", "3 visites sans compte par heure au plus depuis ta connexion. Réessaie plus tard, ou inscris-toi\u00a0!"

        assert_difference("Visit.guest.count") { post restaurant_visits_path(spots[0]), params: { visit: guest_params }, headers: network(2) }
      end
      travel 61.minutes do
        assert_difference("Visit.guest.count") { post restaurant_visits_path(spots[3]), params: { visit: guest_params }, headers: network(1) }
      end
    end

    # L'adresse n'est jamais dans les clés : une empreinte, la même pour une même connexion.
    assert_not keys.empty?
    keys.each do |key|
      assert_no_match(/198\.51\.100/, key)
      assert_match(/\Aguest-visits:(hour|day:\d{4}-\d\d-\d\d:\d+):\h{32}\z/, key)
    end
    assert_equal 2, keys.map { |key| key[/\h{32}\z/] }.uniq.size
  end

  test "envois par connexion : au plus 10 par heure, réussis ou non" do
    require_vips
    with_rate_limit_store do
      freeze_time do
        10.times { post restaurant_visits_path(@restaurant), params: { visit: guest_params(rights_waived: nil).compact }, headers: network(1) }
        assert_response :unprocessable_entity
        post restaurant_visits_path(@restaurant), params: { visit: guest_params }, headers: network(1)
        assert_response :too_many_requests
        assert_select "[role=alert]", /par heure au plus depuis ta connexion/
        assert_select "textarea[name='visit[comment]']"
        post restaurant_visits_path(@restaurant), params: { visit: guest_params(rights_waived: nil).compact }, headers: network(2)
        assert_response :unprocessable_entity
      end
    end
  end

  test "la file sans compte est bornée pour tous les visiteurs ensemble" do
    require_vips
    with_constant(Visit, :MAX_PENDING_GUESTS, 2) do
      guest_visit("love", restaurants(:nouveau), moderated: false)
      guest_visit("stop", restaurants(:brasserie), moderated: false)
      guest_visit("stop", restaurants(:petit_cafe)) # validée : hors de la file
      assert_no_difference [ "Visit.count", "ActiveStorage::Blob.count" ] do
        perform_enqueued_jobs(only: [ PurgePhotoJob, ActiveStorage::PurgeJob ]) { post restaurant_visits_path(@restaurant), params: { visit: guest_params } }
      end
      assert_response :unprocessable_entity
      assert_select "[role=alert] li", "Trop de visites sans compte attendent la modération. Réessaie plus tard, ou inscris-toi\u00a0!"

      # Les comptes ont leur propre file.
      sign_in_as users(:alice)
      assert_difference("Visit.count") { post restaurant_visits_path(@restaurant), params: { visit: rated.merge(new_photos: [ upload ]) } }
    end
  end

  test "l'avis sans compte est publié avec la visite, sans pseudo, et n'entre pas dans l'avis moyen" do
    visit = guest_visit("love", restaurants(:nouveau), enthusiasm: 2, welcome: 2, ending: 2, comment: "Une madeleine maison, tiède et parfaite.")
    get restaurant_path(restaurants(:nouveau))
    assert_select "#visitor-review dl", count: 0
    assert_select "#latest-biscuit .adv-nothing"
    get visit_path(visit)
    assert_select "#visit_#{visit.id}", text: /Une madeleine maison/
    assert_select "#visit_#{visit.id}", text: /Par quelqu'un sans compte \(équipe Love Speculoos\)/
  end

  private

  def guest_params(**changes)
    { team: "love", accompaniment: "speculoos", rights_waived: "1", comment: "Un carré de chocolat", new_photos: [ upload ] }.merge(changes)
  end

  def network(number)
    { "REMOTE_ADDR" => "198.51.100.#{number}" }
  end

  # Comme with_rate_limit_store, en gardant les clés écrites.
  def with_recorded_store
    keys = []
    memory = ActiveSupport::Cache::MemoryStore.new
    store = ApplicationController.cache_store
    store.define_singleton_method(:increment) do |key, amount, **options|
      keys << key if key.start_with?("guest-visits:")
      memory.increment(key, amount, **options)
    end
    store.define_singleton_method(:delete) { |key, *| memory.delete(key) }
    yield
    keys.uniq
  ensure
    store.singleton_class.remove_method(:increment, :delete)
  end

  def with_constant(owner, name, value)
    previous = owner.const_get(name)
    silence_warnings { owner.const_set(name, value) }
    yield
  ensure
    silence_warnings { owner.const_set(name, previous) }
  end
end
