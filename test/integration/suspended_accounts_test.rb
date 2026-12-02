require "test_helper"

# Un compte suspendu ne sert plus à rien, et rien ne le dit : les réponses sont celles d'un
# compte inconnu ou d'un lien expiré.
class SuspendedAccountsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ActionMailer::TestHelper

  test "les connexions ouvertes ne valent plus rien, même après la levée de la suspension" do
    sign_in_as users(:alice)
    users(:alice).suspend!
    assert_equal 0, users(:alice).user_sessions.count
    get visits_path
    assert_redirected_to sign_in_path

    # Ouverte au même moment par une requête déjà commencée.
    token = UserSession.start(users(:alice))
    assert_nil UserSession.resume(token)
    users(:alice).unsuspend!
    assert_nil UserSession.resume(token)
  end

  test "un admin suspendu n'a plus accès à la modération" do
    users(:alice).update!(admin: true)
    sign_in_as users(:diane)
    users(:diane).suspend!
    get admin_visits_path
    assert_redirected_to sign_in_path
  end

  test "connexion : même refus qu'un compte inconnu, avec autant de mots de passe hachés" do
    users(:alice).suspend!
    responses = %w[inconnu@example.com alice@example.com].map do |email|
      hashes = count_password_hashes { post sign_in_path, params: { email: email, password: FIXTURE_PASSWORD } }
      assert_nil signed_in_user
      [ hashes, response.status, flash[:alert], response.body.gsub(/name="csrf-token" content="[^"]*"/, "").gsub(/(nonce|csp-nonce" content)="[^"]*"/, "") ]
    end
    assert_equal [ 1, 422 ], responses.first.first(2)
    assert_equal 1, responses.uniq.size

    users(:alice).unsuspend!
    sign_in_as users(:alice)
  end

  test "inscription à nouveau : même réponse, ni e-mail ni changement, activé ou non" do
    %i[alice carole].each do |name|
      users(name).suspend!
      assert_no_changes -> { users(name).reload.attributes } do
        assert_no_emails { perform_enqueued_jobs { post sign_up_path, params: { user: { email: users(name).email, age_confirmed: "1" } } } }
      end
      assert_redirected_to root_path
      assert_equal I18n.t("auth.sign_up_email_sent"), flash[:notice]
    end
  end

  test "activation : un lien déjà reçu répond comme un lien expiré" do
    token = users(:carole).generate_token_for(:activation)
    users(:carole).suspend!
    patch activate_path, params: { token: token, user: { username: "carole", password: "nouveau-mdp", password_confirmation: "nouveau-mdp", team: "love" } }
    assert_redirected_to root_path
    assert_equal I18n.t("auth.invalid_or_expired_token"), flash[:alert]
    assert_not users(:carole).reload.activated?
    assert_nil signed_in_user
  end

  test "mot de passe oublié : même réponse, sans e-mail" do
    users(:alice).suspend!
    assert_no_emails { perform_enqueued_jobs { post password_resets_path, params: { email: "alice@example.com" } } }
    assert_redirected_to root_path
    assert_equal I18n.t("auth.password_reset_email_sent"), flash[:notice]
  end

  test "réinitialisation : un lien déjà reçu répond comme un lien expiré" do
    token = users(:alice).generate_token_for(:password_reset)
    users(:alice).suspend!
    patch new_password_path, params: { token: token, user: { password: "tout-nouveau", password_confirmation: "tout-nouveau" } }
    assert_redirected_to root_path
    assert_equal I18n.t("auth.invalid_or_expired_token"), flash[:alert]
    assert users(:alice).reload.authenticate(FIXTURE_PASSWORD)
  end

  test "un admin suspendu n'est plus prévenu des photos signalées" do
    users(:alice).update!(admin: true)
    users(:alice).suspend!
    PhotoReport.report(add_photo_record(visits(:petit_cafe_bob)), nil)
    assert_emails(1) { PhotoReportsAlertJob.perform_now }
    assert_equal [ "diane@example.com" ], ActionMailer::Base.deliveries.last.to
  end

  test "le contenu d'un compte suspendu reste en place" do
    users(:alice).suspend!
    get visit_path(visits(:petit_cafe_alice))
    assert_response :success
    assert_select "#visit_#{visits(:petit_cafe_alice).id}", text: /alice/
  end

  test "un compte suspendu jamais activé n'est pas purgé : son adresse reste prise" do
    users(:carole).suspend!
    users(:carole).update_columns(created_at: 1.year.ago, updated_at: 1.year.ago)
    PurgeUnactivatedAccountsJob.perform_now
    assert User.exists?(users(:carole).id)
  end
end
