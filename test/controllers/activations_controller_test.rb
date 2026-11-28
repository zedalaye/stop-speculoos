require "test_helper"

class ActivationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @carole = users(:carole)
    @token = @carole.generate_token_for(:activation)
  end

  test "le lien d'activation affiche le choix du mot de passe" do
    get activate_path(@token)
    assert_response :success
    assert_select "form[action=?]", activate_path(@token)
  end

  test "définir son mot de passe active le compte et connecte" do
    patch activate_path(@token), params: { user: { password: "nouveau-mdp", password_confirmation: "nouveau-mdp" } }
    assert_redirected_to root_path
    assert @carole.reload.activated?
    assert @carole.authenticate("nouveau-mdp")
    assert_equal @carole.id, session[:user_id]
  end

  test "mot de passe trop court : pas d'activation" do
    patch activate_path(@token), params: { user: { password: "court", password_confirmation: "court" } }
    assert_response :unprocessable_entity
    assert_not @carole.reload.activated?
  end

  test "confirmation différente : pas d'activation" do
    patch activate_path(@token), params: { user: { password: "nouveau-mdp", password_confirmation: "autre-mdp" } }
    assert_response :unprocessable_entity
    assert_not @carole.reload.activated?
  end

  test "mot de passe vide : pas d'activation" do
    patch activate_path(@token), params: { user: { password: "", password_confirmation: "" } }
    assert_response :unprocessable_entity
    assert_not @carole.reload.activated?
  end

  test "jeton invalide : renvoi vers l'accueil" do
    get activate_path("faux-jeton")
    assert_redirected_to root_path
  end

  test "le lien ne sert qu'une fois" do
    patch activate_path(@token), params: { user: { password: "nouveau-mdp", password_confirmation: "nouveau-mdp" } }
    delete sign_out_path

    get activate_path(@token)
    assert_redirected_to root_path
    assert_equal I18n.t("auth.invalid_or_expired_token"), flash[:alert]
  end
end
