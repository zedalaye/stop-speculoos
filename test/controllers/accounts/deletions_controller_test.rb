require "test_helper"

class Accounts::DeletionsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  test "la page de confirmation dit ce qui part et ce qui reste" do
    sign_in_as users(:alice)
    get new_account_deletion_path
    assert_select "main p", "Ton compte, tes visites, tes photos et tes réactions seront supprimés. C'est définitif."
    assert_select "main p", /restaurants que tu as ajoutés.*restent, sans ton nom/
    assert_select "main a[href=?]", account_path, "Annuler"
    assert_select "#last-admin", count: 0
  end

  test "le compte et son contenu disparaissent, ce navigateur est déconnecté" do
    elsewhere = UserSession.start(users(:alice))
    sign_in_as users(:alice)
    token = session[:user_session]
    others = Visit.where.not(user: users(:alice)).ids.sort

    delete_account
    assert_redirected_to root_path
    assert_not User.exists?(users(:alice).id)
    assert_empty Visit.where(user_id: users(:alice).id)
    assert_equal others, Visit.ids.sort
    assert_nil session[:user_session]
    [ token, elsewhere ].each { |old| assert_nil UserSession.resume(old) }

    follow_redirect!
    assert_select ".flash-notice", /Ton compte est supprimé/
    get account_path
    assert_redirected_to sign_in_path
  end

  test "ensuite, l'adresse et le pseudo se comportent comme s'ils n'avaient jamais existé" do
    reset, activation = users(:alice).generate_token_for(:password_reset), users(:alice).generate_token_for(:activation)
    sign_in_as users(:alice)
    delete_account

    post sign_in_path, params: { email: "alice@example.com", password: FIXTURE_PASSWORD }
    assert_equal I18n.t("auth.invalid_credentials"), flash[:alert]
    { new_password_path => reset, activate_path => activation }.each do |path, token|
      patch path, params: { token: token, user: { username: "x", password: "tout-nouveau", password_confirmation: "tout-nouveau", team: "stop" } }
      assert_equal I18n.t("auth.invalid_or_expired_token"), flash[:alert]
    end
    assert_no_enqueued_emails_for("alice@example.com")
    perform_enqueued_jobs { post sign_up_path, params: { user: { email: "alice@example.com", age_confirmed: "1" } } }
    assert_not User.find_by!(email: "alice@example.com").activated?
    assert User.new(username: "alice").tap(&:validate).errors[:username].empty?
  end

  test "mauvais mot de passe : rien ne disparaît" do
    sign_in_as users(:alice)
    [ "mauvais", "", "#{FIXTURE_PASSWORD}#{"x" * 72}" ].each do |wrong|
      assert_no_difference([ "User.count", "Visit.count", "Reaction.count", "UserSession.count" ]) { delete_account(wrong) }
      assert_response :unprocessable_entity
      assert_equal [ "Ce n'est pas ton mot de passe actuel." ], css_select("main [role=alert]").map(&:text)
      assert_select "input[type=password][value]", count: 0
    end
    assert_equal users(:alice), signed_in_user
  end

  test "dernier admin : refusé, la page dit pourquoi" do
    sign_in_as users(:diane)
    get new_account_deletion_path
    assert_select "#last-admin", /dernier admin/
    assert_select "main form", count: 0

    assert_no_difference("User.count") { delete_account }
    assert_response :unprocessable_entity
    assert_select "#last-admin", /dernier admin/
    assert_equal users(:diane), signed_in_user

    # Un admin suspendu ne compte pas.
    users(:bob).update!(admin: true)
    users(:bob).suspend!
    assert_no_difference("User.count") { delete_account }
    assert_response :unprocessable_entity
  end

  test "un admin qui n'est pas le dernier peut partir : ses décisions restent au journal" do
    users(:bob).update!(admin: true)
    sign_in_as users(:diane)
    visit = visits(:petit_cafe_en_attente)
    patch approve_admin_visit_path(visit), params: { version: visit.review_version }
    delete_account
    assert_redirected_to root_path
    action = ModerationAction.sole
    assert_equal [ users(:diane).id, nil, "approve", visit ], [ action.admin_id, action.admin, action.action, action.subject ]
  end

  test "seul son propre compte se supprime" do
    sign_in_as users(:alice)
    delete account_deletion_path, params: { id: users(:bob).id, user_id: users(:bob).id, user: { id: users(:bob).id, email: "bob@example.com", password_challenge: FIXTURE_PASSWORD } }
    assert User.exists?(users(:bob).id)
    assert_not User.exists?(users(:alice).id)
  end

  test "une erreur au milieu : rien n'est supprimé, aucun fichier non plus" do
    add_photo_record(visits(:petit_cafe_alice))
    sign_in_as users(:alice)
    with_method(User, :destroy_row, -> { raise ActiveRecord::StatementInvalid, "panne" }) do
      assert_no_difference([ "User.count", "Visit.count", "Reaction.count", "UserSession.count", "ActiveStorage::Attachment.count" ]) do
        assert_raises(ActiveRecord::StatementInvalid) { delete_account }
      end
    end
    assert_no_enqueued_jobs only: PurgePhotoJob
    assert_equal users(:alice).id, restaurants(:en_attente).reload.user_id
  end

  test "les pages publiques et la modération se passent de l'auteur" do
    restaurants(:nouveau).update!(user: users(:alice))
    gone = visits(:petit_cafe_alice)
    sign_in_as users(:alice)
    bobs = counted_visit(users(:bob), restaurants(:nouveau))
    post visit_photo_report_path(bobs, bobs.ordered_photos.first)
    delete_account

    [ root_path, restaurants_path, restaurant_path(restaurants(:nouveau)), restaurant_path(restaurants(:petit_cafe)) ].each do |path|
      get path
      assert_response :success
      assert_no_match(/\balice\b/, response.body)
    end
    get visit_path(gone)
    assert_response :not_found

    sign_in_as users(:diane)
    get admin_restaurants_path
    assert_select "main", /Le Pas Encore.*auteur inconnu/m
    get admin_photos_path
    assert_select "main", /Signalée par une personne non connectée/
    patch approve_admin_restaurant_path(restaurants(:en_attente)), params: { version: restaurants(:en_attente).reload.review_version }
    assert restaurants(:en_attente).reload.published?
  end

  private

  def delete_account(password = FIXTURE_PASSWORD)
    delete account_deletion_path, params: { user: { password_challenge: password } }
  end

  def assert_no_enqueued_emails_for(email)
    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs { post password_resets_path, params: { email: email } }
    assert_empty ActionMailer::Base.deliveries
  end
end
