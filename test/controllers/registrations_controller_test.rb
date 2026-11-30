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
    assert_equal I18n.t("user_mailer.activation.subject", app: I18n.t("app.name")), last_mail.subject
    assert_nil signed_in_user
  end

  test "adresse d'un compte en attente : nouveau lien, sans nouveau compte" do
    assert_no_difference -> { User.count } do
      assert_emails(1) { sign_up " Carole@Example.com " }
    end
    assert_equal [ "carole@example.com" ], last_mail.to
    assert_equal I18n.t("user_mailer.activation.subject", app: I18n.t("app.name")), last_mail.subject
  end

  test "adresse d'un compte activé : e-mail d'information, compte inchangé" do
    assert_no_difference -> { User.count } do
      assert_no_changes -> { users(:alice).reload.attributes } do
        assert_emails(1) { sign_up "alice@example.com" }
      end
    end
    assert_equal I18n.t("user_mailer.already_registered.subject", app: I18n.t("app.name")), last_mail.subject
    assert_no_match %r{/activate}, last_mail.to_s
  end

  test "même réponse et mêmes requêtes SQL que l'adresse soit inconnue, en attente ou activée" do
    responses = %w[dora@example.com carole@example.com alice@example.com].map do |email|
      queries = capture_sql { post sign_up_path, params: { user: { email: email, age_confirmed: "1" } } }
      [ response.status, response.location, flash[:notice], queries ]
    end
    assert_equal [ [ 302, root_url, I18n.t("auth.sign_up_email_sent"), [] ] ], responses.uniq
    assert_enqueued_jobs 3, only: SignUpJob
  end

  test "adresse mal formée : formulaire réaffiché, rien d'envoyé" do
    [ "", "pas-un-email", "a@b.fr\nBcc: x@example.com", "#{'a' * 250}@example.com", [ "dora@example.com" ] ].each do |email|
      assert_no_enqueued_jobs { post sign_up_path, params: { user: { email: email, age_confirmed: "1" } } }
      assert_includes [ 400, 422 ], response.status
    end
  end

  test "le formulaire demande l'âge par une case obligatoire, avec le lien vers les données" do
    { "fr" => [ "J'ai 15 ans ou plus", "Données personnelles" ], "en" => [ "I am 15 or older", "Personal data" ] }.each do |locale, (label, link)|
      get sign_up_path, headers: { "Accept-Language" => locale }
      assert_select "input[type=checkbox][name='user[age_confirmed]'][value='1'][required]:not([checked])"
      assert_select "label[for=user_age_confirmed]", label
      assert_select "main a[href=?]", privacy_path, link
    end
  end

  test "sans la case de l'âge : refus côté serveur, rien de compté ni d'envoyé, et même réponse pour toute adresse" do
    [ nil, "", "0", "true", [ "1" ] ].each do |value|
      responses = %w[dora@example.com carole@example.com alice@example.com].map do |email|
        queries = nil
        assert_no_difference -> { User.count } do
          assert_no_enqueued_jobs do
            queries = capture_sql { post sign_up_path, params: { user: { email: email, age_confirmed: value }.compact } }
          end
        end
        [ response.status, css_select("[role=alert] li").map(&:text), queries ]
      end
      assert_equal [ [ 422, [ "Confirme que tu as 15 ans ou plus." ], [] ] ], responses.uniq, value.inspect
    end
    assert_select "input[name='user[email]'][value=?]", "alice@example.com"
  end

  test "sans la case, le plafond d'e-mails du site n'est pas entamé" do
    spent = false
    with_method(EmailBudget, :spend, -> { spent = true }) do
      post sign_up_path, params: { user: { email: "dora@example.com" } }
    end
    assert_response :unprocessable_entity
    assert_not spent
  end

  test "adresse mal formée et case absente : les deux erreurs ; la case cochée reste cochée" do
    post sign_up_path, params: { user: { email: "pas-un-email" } }
    assert_select "[role=alert] li", 2

    post sign_up_path, params: { user: { email: "pas-un-email", age_confirmed: "1" } }
    assert_select "[role=alert] li", 1
    assert_select "input[type=checkbox][checked]"
  end

  test "l'inscription ne permet de choisir ni activated_at ni le pseudo" do
    perform_enqueued_jobs do
      post sign_up_path, params: { user: { email: "eve@example.com", age_confirmed: "1", username: "eve", activated_at: Time.current } }
    end
    user = User.find_by!(email: "eve@example.com")
    assert_not user.activated?
    assert_nil user.username
  end

  private

  def sign_up(email)
    perform_enqueued_jobs { post sign_up_path, params: { user: { email: email, age_confirmed: "1" } } }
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
