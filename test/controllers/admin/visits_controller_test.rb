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

  test "la file liste les seules visites en attente, la plus ancienne d'abord" do
    older = Visit.create!(user: users(:alice), restaurant: restaurants(:nouveau), has_speculoos: false, created_at: 1.year.ago)
    rejected = Visit.create!(user: users(:alice), restaurant: restaurants(:nouveau), has_speculoos: false, rejected_at: Time.current)

    sign_in_as users(:diane)
    get admin_visits_path
    assert_response :success
    assert_select "#pending-count", "2 visites en attente"
    assert_equal [ older, @visit ].map { |visit| "visit_#{visit.id}" }, css_select("#moderation-queue [id^=visit_]").pluck("id")
    assert_select "#visit_#{rejected.id}", count: 0
    assert_select "form[action=?] input[name=version][value=?]", decision_path(:approve), @visit.review_version
    assert_select "form[action=?] input[name=version][value=?]", decision_path(:reject), @visit.review_version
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

  test "modérer une visite inconnue donne une 404" do
    sign_in_as users(:diane)
    patch approve_admin_visit_path(id: 0), params: { version: "x" }
    assert_response :not_found
  end

  test "la file signale une visite dont le restaurant n'est pas publié" do
    visit = Visit.create!(user: users(:alice), restaurant: restaurants(:en_attente), has_speculoos: false)
    sign_in_as users(:diane)
    get admin_visits_path
    assert_select "article:has(#visit_#{visit.id})", text: /En attente de modération/
    assert_select "#moderation-tabs a[href=?]", admin_restaurants_path, text: "Restaurants (1)"
  end

  test "la modération est traduite en anglais" do
    sign_in_as users(:diane)
    get admin_visits_path, headers: { "Accept-Language" => "en" }
    assert_select "#pending-count", "1 pending visit"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  private

  def decision_path(decision)
    polymorphic_path([ :admin, @visit ], action: decision)
  end

  def assert_pending
    @visit.reload
    assert_not @visit.moderated?
    assert_not @visit.rejected?
  end
end
