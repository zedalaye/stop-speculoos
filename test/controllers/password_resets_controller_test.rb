require "test_helper"

class PasswordResetsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  test "affiche le formulaire de demande" do
    get new_password_reset_path
    assert_response :success
    assert_select "form[action=?]", password_resets_path
  end

  test "demande pour un compte activé : e-mail envoyé" do
    assert_enqueued_email_with UserMailer, :password_reset, args: [ users(:alice) ] do
      post password_resets_path, params: { email: "alice@example.com" }
    end
    assert_redirected_to root_path
  end

  test "même réponse pour un e-mail inconnu ou un compte non activé, sans envoi" do
    %w[inconnu@example.com carole@example.com].each do |email|
      assert_no_enqueued_emails do
        post password_resets_path, params: { email: email }
      end
      assert_redirected_to root_path
      assert_equal I18n.t("auth.password_reset_email_sent"), flash[:notice]
    end
  end

  test "changement de mot de passe avec un jeton valide" do
    token = users(:alice).generate_token_for(:password_reset)
    get edit_password_reset_path(token)
    assert_response :success

    patch password_reset_path(token), params: { user: { password: "tout-nouveau", password_confirmation: "tout-nouveau" } }
    assert_redirected_to sign_in_path
    assert users(:alice).reload.authenticate("tout-nouveau")
  end

  test "confirmation différente ou mot de passe vide : refus" do
    token = users(:alice).generate_token_for(:password_reset)
    [ %w[tout-nouveau autre-chose], [ "", "" ] ].each do |password, confirmation|
      patch password_reset_path(token), params: { user: { password: password, password_confirmation: confirmation } }
      assert_response :unprocessable_entity
    end
    assert users(:alice).reload.authenticate(FIXTURE_PASSWORD)
  end

  test "le jeton ne sert plus une fois le mot de passe changé" do
    token = users(:alice).generate_token_for(:password_reset)
    patch password_reset_path(token), params: { user: { password: "tout-nouveau", password_confirmation: "tout-nouveau" } }

    get edit_password_reset_path(token)
    assert_redirected_to root_path
  end

  test "jeton expiré : renvoi vers l'accueil" do
    token = users(:alice).generate_token_for(:password_reset)
    travel 16.minutes do
      get edit_password_reset_path(token)
      assert_redirected_to root_path
    end
  end
end
