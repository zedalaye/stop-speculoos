require "test_helper"

class ActivationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @carole = users(:carole)
    @token = @carole.generate_token_for(:activation)
  end

  test "le lien d'activation affiche le choix du mot de passe" do
    get activate_path
    assert_response :success
    assert_select "form[action=?] input[type=hidden][name=token]", activate_path
    assert_select "[data-controller=fragment-token]"
  end

  test "définir son mot de passe active le compte et connecte" do
    patch activate_path, params: { token: @token, user: { username: "carole", password: "nouveau-mdp", password_confirmation: "nouveau-mdp", team: "love" } }
    assert_redirected_to root_path
    assert @carole.reload.activated?
    assert @carole.authenticate("nouveau-mdp")
    assert_equal @carole, signed_in_user
  end

  test "le pseudo se choisit à l'activation, et doit être libre" do
    [ "", "ab", "Alice", "a1ice", "аlice" ].each do |username|
      patch activate_path, params: { token: @token, user: { username: username, password: "nouveau-mdp", password_confirmation: "nouveau-mdp", team: "love" } }
      assert_response :unprocessable_entity
      assert_not @carole.reload.activated?
      assert_nil signed_in_user
    end

    patch activate_path, params: { token: @token, user: { username: " Caro ", password: "nouveau-mdp", password_confirmation: "nouveau-mdp", team: "love" } }
    assert_redirected_to root_path
    assert_equal "caro", @carole.reload.username
  end

  test "l'activation renouvelle la session et ramène à la page demandée" do
    get visits_path
    before = session.id.to_s
    patch activate_path, params: { token: @token, user: { username: "carole", password: "nouveau-mdp", password_confirmation: "nouveau-mdp", team: "love" } }
    assert_redirected_to visits_path
    assert_not_equal before, session.id.to_s
  end

  test "mot de passe trop court : pas d'activation" do
    patch activate_path, params: { token: @token, user: { password: "court", password_confirmation: "court" } }
    assert_response :unprocessable_entity
    assert_select "input[type=hidden][name=token][value=?]", @token
    assert_not @carole.reload.activated?
  end

  test "confirmation différente : pas d'activation" do
    patch activate_path, params: { token: @token, user: { password: "nouveau-mdp", password_confirmation: "autre-mdp" } }
    assert_response :unprocessable_entity
    assert_not @carole.reload.activated?
  end

  test "mot de passe vide : pas d'activation" do
    patch activate_path, params: { token: @token, user: { password: "", password_confirmation: "" } }
    assert_response :unprocessable_entity
    assert_not @carole.reload.activated?
  end

  test "sans équipe choisie : pas d'activation, avec un message" do
    { "fr" => "Choisis ton équipe.", "en" => "Choose your team." }.each do |locale, message|
      [ {}, { team: "" }, { team: "autre" }, { team: [ "stop" ] } ].each do |team|
        patch activate_path, params: { token: @token, user: { username: "carole", password: "nouveau-mdp", password_confirmation: "nouveau-mdp", **team } }, headers: { "Accept-Language" => locale }
        assert_response :unprocessable_entity
        assert_equal [ message ], css_select("[role=alert] li").map(&:text)
        assert_select "input[name='user[username]'][value=carole]"
        assert_not @carole.reload.activated?
      end
    end
  end

  test "l'équipe choisie est enregistrée avec sa date" do
    get activate_path
    assert_select "fieldset legend", "Choisis ton équipe"
    assert_select "fieldset input[type=radio][name='user[team]'][required]:not([checked])", count: 2

    freeze_time do
      patch activate_path, params: { token: @token, user: { username: "carole", password: "nouveau-mdp", password_confirmation: "nouveau-mdp", team: "stop" } }
      assert_equal [ "stop", Time.current ], @carole.reload.values_at(:team, :team_chosen_at)
    end
  end

  test "jeton invalide : renvoi vers l'accueil" do
    [ "faux-jeton", "", nil, [ @token ] ].each do |token|
      patch activate_path, params: { token: token, user: { username: "carole", password: "nouveau-mdp", password_confirmation: "nouveau-mdp", team: "love" } }
      assert_redirected_to root_path
      assert_nil signed_in_user
    end
    assert_not @carole.reload.activated?
  end

  test "le lien ne sert qu'une fois" do
    patch activate_path, params: { token: @token, user: { username: "carole", password: "nouveau-mdp", password_confirmation: "nouveau-mdp", team: "love" } }
    delete sign_out_path

    patch activate_path, params: { token: @token, user: { username: "carole", password: "autre-mdp-long", password_confirmation: "autre-mdp-long" } }
    assert_redirected_to root_path
    assert @carole.reload.authenticate("nouveau-mdp")
    assert_equal I18n.t("auth.invalid_or_expired_token"), flash[:alert]
  end
end
