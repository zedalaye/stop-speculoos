require "test_helper"

class RegistrationsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ActionMailer::TestHelper

  test "affiche le formulaire d'inscription, sans pseudo" do
    get sign_up_path
    assert_response :success
    assert_select "form[action=?]", sign_up_path
    assert_select "[name='user[username]']", count: 0
  end

  test "inscription : compte non activé et e-mail d'activation envoyé" do
    assert_difference -> { User.count } do
      assert_emails(1) { sign_up "dora@example.com" }
    end
    assert_redirected_to root_path
    assert_not User.find_by!(email: "dora@example.com").activated?
    assert_equal I18n.t("user_mailer.activation.subject"), last_mail.subject
    assert_nil session[:user_id]
  end

  test "adresse d'un compte en attente : nouveau lien, sans nouveau compte" do
    assert_no_difference -> { User.count } do
      assert_emails(1) { sign_up " Carole@Example.com " }
    end
    assert_equal [ "carole@example.com" ], last_mail.to
    assert_equal I18n.t("user_mailer.activation.subject"), last_mail.subject
  end

  test "adresse d'un compte activé : e-mail d'information, compte inchangé" do
    assert_no_difference -> { User.count } do
      assert_no_changes -> { users(:alice).reload.attributes } do
        assert_emails(1) { sign_up "alice@example.com" }
      end
    end
    assert_equal I18n.t("user_mailer.already_registered.subject"), last_mail.subject
    assert_no_match %r{/activate/}, last_mail.to_s
  end

  test "même réponse et mêmes requêtes SQL que l'adresse soit inconnue, en attente ou activée" do
    responses = %w[dora@example.com carole@example.com alice@example.com].map do |email|
      queries = capture_sql { post sign_up_path, params: { user: { email: email } } }
      [ response.status, response.location, flash[:notice], queries ]
    end
    assert_equal [ [ 302, root_url, I18n.t("auth.sign_up_email_sent"), [] ] ], responses.uniq
    assert_enqueued_jobs 3, only: SignUpJob
  end

  test "adresse mal formée : formulaire réaffiché, rien d'envoyé" do
    [ "", "pas-un-email", "a@b.fr\nBcc: x@example.com", "#{'a' * 250}@example.com", [ "dora@example.com" ] ].each do |email|
      assert_no_enqueued_jobs { post sign_up_path, params: { user: { email: email } } }
      assert_includes [ 400, 422 ], response.status
    end
  end

  test "l'inscription ne permet de choisir ni activated_at ni le pseudo" do
    perform_enqueued_jobs do
      post sign_up_path, params: { user: { email: "eve@example.com", username: "eve", activated_at: Time.current } }
    end
    user = User.find_by!(email: "eve@example.com")
    assert_not user.activated?
    assert_nil user.username
  end

  test "l'adresse n'apparaît pas dans les logs des jobs" do
    assert_not SignUpJob.log_arguments
    assert_not PasswordResetJob.log_arguments
  end

  private

  def sign_up(email)
    perform_enqueued_jobs { post sign_up_path, params: { user: { email: email } } }
  end

  def last_mail
    ActionMailer::Base.deliveries.last
  end

  def capture_sql
    queries = []
    callback = ->(*, payload) { queries << payload[:sql] unless payload[:name].in?([ "SCHEMA", "TRANSACTION" ]) }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    queries
  end
end
