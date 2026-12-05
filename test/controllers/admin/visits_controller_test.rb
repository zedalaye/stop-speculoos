require "test_helper"

class Admin::VisitsControllerTest < ActionDispatch::IntegrationTest
  setup { @visit = visits(:petit_cafe_en_attente) }

  test "la modération demande d'être connecté" do
    get admin_visits_path
    assert_redirected_to sign_in_path

    %i[approve reject].each do |decision|
      patch decision_path(decision), params: { version: @visit.review_version }
      assert_redirected_to sign_in_path
    end
    assert_pending
  end

  test "la modération n'existe pas pour un compte ordinaire, même auteur de la visite" do
    [ users(:alice), users(:bob) ].each do |user|
      sign_in_as user
      get admin_visits_path
      assert_response :not_found

      %i[approve reject].each do |decision|
        patch decision_path(decision), params: { version: @visit.review_version }
        assert_response :not_found
      end
      assert_pending
      delete sign_out_path
    end
  end

  test "le rôle admin retiré prend effet immédiatement" do
    sign_in_as users(:diane)
    users(:diane).update!(admin: false)
    get admin_visits_path
    assert_response :not_found
  end

  test "le lien de modération n'est montré qu'aux admins" do
    get root_path
    assert_select "nav a[href=?]", admin_visits_path, count: 0

    sign_in_as users(:alice)
    get root_path
    assert_select "nav a[href=?]", admin_visits_path, count: 0
    delete sign_out_path

    sign_in_as users(:diane)
    get root_path
    assert_select "nav a[href=?]", admin_visits_path
  end

  test "le menu compte, pour un admin seulement, ce qui attend une décision" do
    PhotoReport.report(add_photo_record(visits(:petit_cafe_alice)), nil)
    sign_in_as users(:alice)
    get root_path
    assert_select "nav", text: /Modération/, count: 0
    delete sign_out_path

    sign_in_as users(:diane)
    get root_path
    assert_select "nav a[href=?]", admin_visits_path, "Modération (3)" # une visite, un restaurant, une photo
    get root_path, headers: { "Accept-Language" => "en" }
    assert_select "nav a[href=?]", admin_visits_path, "Moderation (3)"

    PhotoReport.delete_all
    Visit.pending_moderation.each(&:approve!)
    get root_path
    assert_select "nav a[href=?]", admin_visits_path, "Modération (1)"
    Restaurant.pending_moderation.each(&:approve!)
    get root_path
    assert_select "nav a[href=?]", admin_visits_path, "Modération"
  end

  test "la file liste les seules visites en attente, la plus ancienne d'abord" do
    older = Visit.create!(user: users(:alice), restaurant: restaurants(:nouveau), **rated, created_at: 1.year.ago)
    rejected = Visit.create!(user: users(:alice), restaurant: restaurants(:nouveau), **rated, rejected_at: Time.current)

    sign_in_as users(:diane)
    get admin_visits_path
    assert_response :success
    assert_select "#pending-count", "2 visites en attente"
    assert_equal [ older, @visit ].map { |visit| "visit_#{visit.id}" }, css_select("#moderation-queue [id^=visit_]").pluck("id")
    assert_select "#visit_#{rejected.id}", count: 0
    assert_select "form[action=?] input[name=version][value=?]", decision_path(:approve), @visit.review_version
    assert_select "form[action=?] input[name=version][value=?]", decision_path(:reject), @visit.review_version
  end

  test "la file va à tour de rôle entre les auteurs, le plus ancien d'abord" do
    first, second, third = [ 3, 2, 1 ].map { |days| Visit.create!(user: users(:alice), restaurant: restaurants(:nouveau), **rated, created_at: days.days.ago) }
    later = Visit.create!(user: users(:diane), restaurant: restaurants(:nouveau), **rated, created_at: 1.hour.ago)
    @visit.update_columns(created_at: 2.hours.ago)

    sign_in_as users(:diane)
    get admin_visits_path
    assert_equal [ first, @visit, later, second, third ].map { |visit| "visit_#{visit.id}" }, css_select("#moderation-queue [id^=visit_]").pluck("id")
  end

  test "les photos des visites en attente sont visibles dans la file" do
    require_vips
    photo = add_photos(@visit).sole
    sign_in_as users(:diane)
    get admin_visits_path
    assert_select "#visit_#{@visit.id} a[href=?] img[src=?]", visit_photo_path(@visit, photo, :medium), visit_photo_path(@visit, photo, :thumb)
    get visit_photo_path(@visit, photo, :medium)
    assert_response :success
  end

  test "la file et la page de la visite montrent à l'admin tout ce qui fait les points" do
    visit = Visit.create!(user: users(:alice), restaurant: restaurants(:nouveau),
      accompaniment: "other", enthusiasm: 2, atmosphere: 0, welcome: 1, ending: nil, comment: "Un carré de chocolat noir, servi avec le sourire.")
    expected = { "Équipe de la visite" => "Stop Speculoos", "L'envie" => "Mieux que ce que j'attendais",
      "L'équipe" => "Moins bien que ce que j'attendais", "L'accueil" => "Comme je m'y attendais", "Les petits soins" => "Je préfère ne pas me prononcer",
      "La fin de repas" => "Je préfère ne pas me prononcer", "Points si validée" => "9 points (sans la bienvenue)" } # 1 + 6 + 1 + 1

    sign_in_as users(:diane)
    [ admin_visits_path, visit_path(visit) ].each do |path|
      get path
      assert_equal expected, shown_rating(visit), path
      get path, headers: { "Accept-Language" => "en" }
      assert_select "#rating_visit_#{visit.id}", text: /Points if approved\s+9 points/
      assert_no_match(/translation[ _]missing/i, response.body)
    end
  end

  test "une ancienne visite garde ses réponses, sur l'ancienne échelle" do
    visit = Visit.create!(user: users(:alice), restaurant: restaurants(:nouveau), accompaniment: "nothing")
    visit.update_columns(answer_scale: 1, accompaniment: "other", accompaniment_rating: 2, enthusiasm: 3, welcome: 0)
    sign_in_as users(:diane)
    get admin_visits_path
    shown = shown_rating(visit)
    assert_equal [ "Beaucoup (ancienne échelle)", "Énormément (ancienne échelle)", "Pas vraiment (ancienne échelle)", "Je préfère ne pas me prononcer" ],
      shown.values_at("C'était bon et soigné ?", "L'envie", "L'accueil", "La fin de repas")
  end

  test "changer une seule réponse change ce que montre la file" do
    visit = Visit.create!(user: users(:alice), restaurant: restaurants(:nouveau), accompaniment: "other", **Scoring::QUESTIONS.index_with(1))
    sign_in_as users(:diane)
    shown = Scoring::QUESTIONS.map do |attribute|
      visit.update!(attribute => 2)
      get admin_visits_path
      shown_rating(visit)
    end
    assert_equal shown.size, shown.uniq.size
    assert_not shown.first.value?(nil)
  end

  test "une visite d'avant les équipes est signalée sans points" do
    sign_in_as users(:diane)
    get admin_visits_path
    assert_equal "Aucune (visite d'avant les équipes)", shown_rating(@visit)["Équipe de la visite"]
    assert_equal "Aucun (visite sans équipe)", shown_rating(@visit)["Points si validée"]
  end

  test "une visite sans compte est signalée dans la file, avec son point" do
    visit = guest_visit("love", restaurants(:petit_cafe), moderated: false, accompaniment: "speculoos")
    sign_in_as users(:diane)
    get admin_visits_path
    assert_select "#moderation_visit_#{visit.id} .guest-badge", "Visite sans compte"
    assert_select "#moderation_visit_#{visit.id} .guest-check", /sans personne visible/
    assert_select "#moderation_visit_#{visit.id}", text: /quelqu'un sans compte \(équipe Love Speculoos\)/
    assert_equal [ "Love Speculoos", "Visite sans compte", "1 point (sans la bienvenue)" ], shown_rating(visit).values_at("Équipe de la visite", "Auteur", "Points si validée")

    patch approve_admin_visit_path(visit), params: { version: visit.review_version }
    assert visit.reload.moderated?
    assert_equal 1, Scoreboard.global.total("love")
  end

  test "une visite modifiée après validation est signalée jusqu'à la décision" do
    visit = counted_visit(users(:alice), restaurants(:nouveau))
    sign_in_as users(:diane)
    notice = "Modifiée après validation, le #{I18n.l(Date.current, format: :visit)}"

    [ :approve!, :reject! ].each do |decision|
      visit.reload.update!(moderated: true, rejected_at: nil)
      get visit_path(visit)
      assert_no_match "Modifiée après validation", response.body

      assert visit.revise({ ending: visit.ending.zero? ? 2 : 0 })
      assert visit.revise({ comment: "Encore #{decision}" })
      [ admin_visits_path, visit_path(visit) ].each do |path|
        get path
        assert_select "#rating_visit_#{visit.id} p", notice
      end

      visit.reload.public_send(decision)
      assert_nil visit.reload.revised_after_approval_at
    end

    # Après un refus, l'ancienne validation ne compte plus ; sans changement, rien à signaler.
    assert visit.revise({ ending: 2 })
    assert_nil visit.revised_after_approval_at
    visit.approve!
    assert visit.revise({ ending: 2 })
    assert_nil visit.revised_after_approval_at
    assert visit.moderated?
  end

  test "ni l'auteur, ni un membre, ni un visiteur ne voient ces informations" do
    visit = counted_visit(users(:alice), restaurants(:nouveau))
    get visit_path(visit)
    assert_select "#rating_visit_#{visit.id}", count: 0
    sign_in_as users(:bob)
    get visit_path(visit)
    assert_select "#rating_visit_#{visit.id}", count: 0
    delete sign_out_path

    assert visit.revise({ ending: 2 })
    sign_in_as users(:alice)
    [ visit_path(visit), visits_path ].each do |path|
      get path
      assert_select "#visit_#{visit.id}"
      assert_select "#rating_visit_#{visit.id}", count: 0
      assert_no_match(/Modifiée après validation|Note de la visite/, response.body)
    end
  end

  test "file vide" do
    @visit.reject!
    sign_in_as users(:diane)
    get admin_visits_path
    assert_select "#pending-count", "Aucune visite en attente."
  end

  test "approuver publie la visite sur la fiche du restaurant" do
    sign_in_as users(:diane)
    patch decision_path(:approve), params: { version: @visit.review_version }
    assert_redirected_to admin_visits_path
    assert_equal "Visite approuvée.", flash[:notice]
    assert @visit.reload.moderated?

    get restaurant_path(@visit.restaurant)
    assert_select "#visit_#{@visit.id}"
  end

  test "refuser conserve la visite sans la publier" do
    sign_in_as users(:diane)
    assert_no_difference -> { Visit.count } do
      patch decision_path(:reject), params: { version: @visit.review_version }
    end
    assert_redirected_to admin_visits_path
    assert_equal "Visite refusée.", flash[:notice]
    assert @visit.reload.rejected?

    get restaurant_path(@visit.restaurant)
    assert_select "#visit_#{@visit.id}", count: 0
  end

  test "une visite déjà validée peut être refusée" do
    visit = visits(:bistrot_bob)
    sign_in_as users(:diane)
    patch reject_admin_visit_path(visit), params: { version: visit.review_version }
    assert visit.reload.rejected?
    assert_not visit.moderated?
  end

  test "la décision est refusée si la visite a changé depuis l'affichage" do
    seen = @visit.review_version
    @visit.update!(comment: "Contenu jamais relu")

    sign_in_as users(:diane)
    %i[approve reject].each do |decision|
      patch decision_path(decision), params: { version: seen }
      assert_redirected_to admin_visits_path
      assert_match(/a changé/, flash[:alert])
    end
    patch decision_path(:approve)
    assert_match(/a changé/, flash[:alert])
    assert_pending
  end

  test "chaque décision est inscrite au journal, une décision refusée ne l'est pas" do
    sign_in_as users(:diane)
    version = @visit.review_version
    patch decision_path(:approve), params: { version: version }
    patch decision_path(:approve), params: { version: version } # double clic
    patch decision_path(:reject), params: { version: "autre" }
    patch decision_path(:reject), params: { version: @visit.reload.review_version }
    restaurant = restaurants(:en_attente)
    patch approve_admin_restaurant_path(restaurant), params: { version: restaurant.review_version }

    assert_equal [ [ "approve", @visit ], [ "reject", @visit ], [ "approve", restaurant ] ], ModerationAction.order(:id).map { |line| [ line.action, line.subject ] }
    assert_equal [ users(:diane).id ], ModerationAction.distinct.pluck(:admin_id)
  end

  test "sans journal, pas de décision" do
    sign_in_as users(:diane)
    %i[approve reject].each do |decision|
      with_failing_journal { patch decision_path(decision), params: { version: @visit.review_version } }
      assert_pending
    end
  end

  test "modérer une visite inconnue donne une 404" do
    sign_in_as users(:diane)
    patch approve_admin_visit_path(id: 0), params: { version: "x" }
    assert_response :not_found
  end

  test "la file signale une visite dont le restaurant n'est pas publié" do
    visit = Visit.create!(user: users(:alice), restaurant: restaurants(:en_attente), **rated)
    sign_in_as users(:diane)
    get admin_visits_path
    assert_select "article:has(#visit_#{visit.id})", text: /En attente de modération/
    assert_select "#moderation-tabs a[href=?]", admin_restaurants_path, text: "Restaurants (1)"
  end

  test "la file signale une photo identique dans la visite d'un autre compte, quel que soit son état" do
    other = visits(:petit_cafe_alice)
    add_photo_record(@visit, checksum: "même")
    add_photo_record(@visit)
    add_photo_record(other, checksum: "même")
    sign_in_as users(:diane)
    [ :approve!, :reject!, -> { other.update!(moderated: false, rejected_at: nil) } ].each do |change|
      change.is_a?(Symbol) ? other.public_send(change) : change.call
      get admin_visits_path
      assert_select "#sharing_photos_visit_#{@visit.id} p", "Photo déjà utilisée dans une autre visite"
      assert_equal [ visit_path(other) ], css_select("#sharing_photos_visit_#{@visit.id} a").pluck("href")
      assert_select "#sharing_photos_visit_#{@visit.id} li", /Par alice/
    end
    assert_select "#sharing_photos_visit_#{other.id} a[href=?]", visit_path(@visit)
    get visit_path(other)
    assert_response :success

    third = counted_visit(users(:diane), restaurants(:nouveau))
    add_photo_record(third, checksum: "même")
    get admin_visits_path, headers: { "Accept-Language" => "en" }
    assert_select "#sharing_photos_visit_#{@visit.id} p", "Photo already used in 2 other visits"
    assert_equal [ other, third ].map { |visit| visit_path(visit) }.sort, css_select("#sharing_photos_visit_#{@visit.id} a").pluck("href").sort
  end

  test "la file ne signale ni une photo différente, ni celle du même compte, ni une photo retirée" do
    add_photo_record(@visit, checksum: "même")
    add_photo_record(visits(:bistrot_bob), checksum: "même")
    add_photo_record(visits(:bistrot_alice), checksum: "autre")
    removed = add_photo_record(visits(:bistrot_alice), checksum: "même")
    sign_in_as users(:diane)
    get admin_visits_path
    assert_select "#sharing_photos_visit_#{@visit.id} a[href=?]", visit_path(visits(:bistrot_alice))

    removed.delete
    get admin_visits_path
    assert_select "#visit_#{@visit.id}"
    assert_select "[id^=sharing_photos]", count: 0
  end

  test "le signalement d'une photo identique n'est montré qu'aux admins, dans la file" do
    other = visits(:petit_cafe_alice)
    [ @visit, other ].each { |visit| add_photo_record(visit, checksum: "même") }
    @visit.approve!
    paths = [ visit_path(@visit), visit_path(other), restaurant_path(other.restaurant) ]
    silent = -> { paths.each { |path| get path; assert_response :success; assert_no_match(/sharing_photos|déjà utilisée/, response.body) } }
    silent.call
    [ users(:alice), users(:bob) ].each do |user|
      sign_in_as user
      silent.call
      [ visits_path, edit_visit_path(user.visits.find_by!(id: [ @visit.id, other.id ])) ].each { |path| get path; assert_no_match(/sharing_photos|déjà utilisée/, response.body) }
      delete sign_out_path
    end
  end

  test "la recherche des photos identiques ne fait pas une requête par photo" do
    share = lambda do |name|
      visit = Visit.create!(user: member("love", name), restaurant: restaurants(:nouveau), **rated)
      place = Restaurant.create!(name: name, address: "7 rue des Arts", latitude: 43.6, longitude: 1.4, user: users(:alice), moderated: true)
      others = Array.new(2) { |number| counted_visit(member("stop", "#{name}#{number}x"), place) }
      3.times { |number| [ visit, *others ].each { |shown| add_photo_record(shown, checksum: "#{name} #{number}") } }
    end
    share.("martin")
    sign_in_as users(:diane)
    get admin_visits_path
    before = queries { get admin_visits_path }
    %w[gaspard firmin basile].each(&share)
    assert_equal before, queries { get admin_visits_path }
    assert_select "[id^=sharing_photos]", count: 4
  end

  test "la modération est traduite en anglais" do
    sign_in_as users(:diane)
    get admin_visits_path, headers: { "Accept-Language" => "en" }
    assert_select "#pending-count", "1 pending visit"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  private

  def queries(&block)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &block)
    count
  end

  # Libellé => valeur, sans rien chercher d'autre que ce qui est affiché.
  def shown_rating(visit)
    terms, values = %w[dt dd].map { |tag| css_select("#rating_visit_#{visit.id} #{tag}").map { |element| element.text.strip } }
    terms.zip(values).to_h
  end

  def decision_path(decision)
    polymorphic_path([ :admin, @visit ], action: decision)
  end

  def assert_pending
    @visit.reload
    assert_not @visit.moderated?
    assert_not @visit.rejected?
  end
end
