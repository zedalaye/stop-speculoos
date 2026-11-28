require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  test "affiche le formulaire de connexion" do
    get sign_in_path
    assert_response :success
    assert_select "form[action=?]", sign_in_path
  end

  test "connexion d'un compte activé" do
    post sign_in_path, params: { email: "alice@example.com", password: FIXTURE_PASSWORD }
    assert_redirected_to root_path
    assert_equal users(:alice).id, session[:user_id]

    follow_redirect!
    assert_select "nav", text: /alice/
  end

  test "l'e-mail est insensible à la casse et aux espaces à la connexion" do
    post sign_in_path, params: { email: " Alice@Example.com ", password: FIXTURE_PASSWORD }
    assert_equal users(:alice).id, session[:user_id]
  end

  test "mauvais mot de passe : refus sans connexion" do
    post sign_in_path, params: { email: "alice@example.com", password: "mauvais" }
    assert_response :unprocessable_entity
    assert_nil session[:user_id]
  end

  test "compte non activé : refus et renvoi vers la connexion" do
    post sign_in_path, params: { email: "carole@example.com", password: "peu importe" }
    assert_redirected_to sign_in_path
    assert_nil session[:user_id]
  end

  test "déconnexion" do
    sign_in_as users(:alice)
    delete sign_out_path
    assert_redirected_to root_path
    assert_nil session[:user_id]
  end

  test "une personne connectée ne revoit pas le formulaire de connexion" do
    sign_in_as users(:alice)
    get sign_in_path
    assert_redirected_to root_path
  end
end
