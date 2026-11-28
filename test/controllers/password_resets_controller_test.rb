require "test_helper"

class PasswordResetsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ActionMailer::TestHelper

  test "affiche le formulaire de demande" do
    get new_password_reset_path
    assert_response :success
    assert_select "form[action=?]", password_resets_path
  end

  test "demande pour un compte activé : e-mail envoyé" do
    assert_emails 1 do
      perform_enqueued_jobs { post password_resets_path, params: { email: " Alice@Example.com " } }
    end
    assert_equal [ "alice@example.com" ], ActionMailer::Base.deliveries.last.to
    assert_redirected_to root_path
  end

  test "même réponse et même job pour un e-mail inconnu, un compte non activé ou activé" do
    %w[inconnu@example.com carole@example.com alice@example.com].each do |email|
      assert_enqueued_jobs 1, only: PasswordResetJob do
        post password_resets_path, params: { email: email }
      end
      assert_redirected_to root_path
      assert_equal I18n.t("auth.password_reset_email_sent"), flash[:notice]
    end
  end

  test "aucun e-mail pour une adresse inconnue, un compte non activé ou une adresse mal formée" do
    [ "inconnu@example.com", "carole@example.com", "pas-un-email", [ "alice@example.com" ] ].each do |email|
      assert_no_emails do
        perform_enqueued_jobs { post password_resets_path, params: { email: email } }
      end
      assert_redirected_to root_path
      assert_equal I18n.t("auth.password_reset_email_sent"), flash[:notice]
    end
  end

  test "changement de mot de passe avec un jeton valide" do
    token = users(:alice).generate_token_for(:password_reset)
    get new_password_path
    assert_response :success
    assert_select "form[action=?] input[type=hidden][name=token]", new_password_path

    patch new_password_path, params: { token: token, user: { password: "tout-nouveau", password_confirmation: "tout-nouveau" } }
    assert_redirected_to sign_in_path
    assert users(:alice).reload.authenticate("tout-nouveau")
  end

  test "confirmation différente ou mot de passe vide : refus" do
    token = users(:alice).generate_token_for(:password_reset)
    [ %w[tout-nouveau autre-chose], [ "", "" ] ].each do |password, confirmation|
      patch new_password_path, params: { token: token, user: { password: password, password_confirmation: confirmation } }
      assert_response :unprocessable_entity
    end
    assert users(:alice).reload.authenticate(FIXTURE_PASSWORD)
  end

  test "le jeton ne sert plus une fois le mot de passe changé" do
    token = users(:alice).generate_token_for(:password_reset)
    patch new_password_path, params: { token: token, user: { password: "tout-nouveau", password_confirmation: "tout-nouveau" } }

    patch new_password_path, params: { token: token, user: { password: "encore-un-autre", password_confirmation: "encore-un-autre" } }
    assert_redirected_to root_path
    assert users(:alice).reload.authenticate("tout-nouveau")
  end

  test "jeton expiré : renvoi vers l'accueil" do
    token = users(:alice).generate_token_for(:password_reset)
    travel 16.minutes do
      patch new_password_path, params: { token: token, user: { password: "tout-nouveau", password_confirmation: "tout-nouveau" } }
      assert_redirected_to root_path
    end
  end
end
