require "test_helper"

class AccountsControllerTest < ActionDispatch::IntegrationTest
  NEW_PASSWORD = "tout-nouveau-mdp".freeze

  # Toutes les actions de « Mon compte », avec de bons paramètres.
  ACTIONS = [
    [ :get, "/account" ],
    [ :patch, "/account/password", { user: { password_challenge: FIXTURE_PASSWORD, password: NEW_PASSWORD, password_confirmation: NEW_PASSWORD } } ],
    [ :delete, "/account/other_sessions" ],
    [ :get, "/account/deletion/new" ],
    [ :delete, "/account/deletion", { user: { password_challenge: FIXTURE_PASSWORD } } ]
  ].freeze

  test "sans connexion, aucune action" do
    assert_nothing_changed(users(:alice)) do
      ACTIONS.each do |method, path, params|
        send(method, path, params: params)
        assert_redirected_to sign_in_path, path
      end
    end
  end

  test "compte suspendu, ou supprimé, pendant la connexion : aucune action" do
    ACTIONS.each do |method, path, params|
      sign_in_as users(:alice)
      users(:alice).suspend!
      assert_nothing_changed(users(:alice)) { send(method, path, params: params) }
      assert_redirected_to sign_in_path, path
      users(:alice).unsuspend!
    end

    sign_in_as users(:bob)
    users(:bob).delete_account!
    ACTIONS.each do |method, path, params|
      send(method, path, params: params)
      assert_redirected_to sign_in_path, path
    end
  end

  # Ce que fait une autre requête juste après la vérification de la connexion.
  test "suspendu au milieu de la requête : rien ne change" do
    sign_in_as users(:alice)
    meanwhile(-> { User.find(user_id).suspend! }) { delete_account }
    assert_response :not_found
    assert_equal 0, users(:alice).user_sessions.count

    [ -> { change_password }, -> { delete account_other_sessions_path } ].each do |action|
      users(:alice).unsuspend!
      reset!
      sign_in_as users(:alice)
      meanwhile(-> { User.find(user_id).suspend! }, &action)
      assert_back_to_sign_in
      assert_equal 0, users(:alice).user_sessions.count
    end
    assert users(:alice).reload.authenticate(FIXTURE_PASSWORD)
  end

  test "connexion fermée au milieu de la requête : rien ne change, retour à la connexion" do
    [ -> { change_password }, -> { delete account_other_sessions_path } ].each do |action|
      reset!
      sign_in_as users(:alice)
      other = UserSession.start(users(:alice))
      meanwhile(-> { UserSession.where(id: id).delete_all }, &action)
      assert_back_to_sign_in
      assert UserSession.resume(other), "l'autre connexion reste"
      assert users(:alice).reload.authenticate(FIXTURE_PASSWORD)
      users(:alice).user_sessions.delete_all
    end
  end

  test "supprimé au milieu de la requête : introuvable" do
    [ -> { change_password }, -> { delete account_other_sessions_path }, -> { delete_account } ].each_with_index do |action, n|
      user = member("stop", "fugace#{n}")
      reset!
      sign_in_as user
      meanwhile(-> { User.find(user_id).delete_account! }, &action)
      assert_response :not_found
      assert_not User.exists?(user.id)
    end
  end

  test "si la nouvelle connexion ne peut pas s'ouvrir, rien ne change" do
    sign_in_as users(:alice)
    other = UserSession.start(users(:alice))
    with_method(UserSession.singleton_class, :start, ->(_) { raise ActiveRecord::StatementInvalid, "panne" }) do
      assert_nothing_changed(users(:alice)) do
        [ -> { change_password }, -> { delete account_other_sessions_path } ].each { |action| assert_raises(ActiveRecord::StatementInvalid, &action) }
      end
    end
    assert UserSession.resume(other)
  end

  test "sans jeton CSRF, aucune action" do
    sign_in_as users(:alice)
    with_forgery_protection do
      assert_nothing_changed(users(:alice)) do
        ACTIONS.reject { |method,| method == :get }.push([ :patch, "/team", { user: { team: "love" } } ]).each do |method, path, params|
          send(method, path, params: params)
          assert_response :unprocessable_entity, path
        end
      end
    end
  end

  test "aucune action en GET" do
    sign_in_as users(:alice)
    %w[/account/password /account/other_sessions /account/deletion].each do |path|
      get path
      assert_response :not_found
    end
  end

  test "la page : équipe, mot de passe, connexions, suppression, dans les deux langues" do
    sign_in_as users(:alice)
    { "fr" => [ "Mon compte", "Mes points", "Mon équipe", "Changer de mot de passe", "Tes connexions", "Supprimer mon compte" ],
      "en" => [ "My account", "My points", "My team", "Change your password", "Your sessions", "Delete my account" ] }.each do |locale, titles|
      get account_path, headers: { "Accept-Language" => locale }
      assert_response :success
      assert_equal titles, css_select("main h1, main h2").map(&:text)
      assert_select "nav a[href=?][aria-current=page]", account_path, titles.first
      assert_select "#password input[type=password][required]", count: 3
      assert_select "#password input[autocomplete=current-password]:not([value])", count: 1
      assert_select "#deletion a[href=?]", new_account_deletion_path
      ids = css_select("[id]").pluck("id")
      assert_equal ids.uniq, ids
      css_select("main label[for]").each { |label| assert_includes ids, label["for"] }

      get new_account_deletion_path, headers: { "Accept-Language" => locale }
      assert_select "main form[action=?] input[type=password][required]", account_deletion_path, count: 1
      assert_no_match(/translation[ _]missing/i, response.body)
    end
  end

  test "mes points : ceux de mes visites acceptées, bienvenue comprise, pour l'équipe de chaque visite" do
    fan = member("stop", "compteuse")
    sign_in_as fan
    get account_path
    assert_select "#points h2", "Mes points"
    assert_select "#no-points", "Pas encore de points. Ta première visite acceptée rapporte ses points, plus 10 de bienvenue pour ton équipe\u00a0!"

    counted_visit(fan, restaurants(:nouveau), accompaniment: "other", enthusiasm: nil, welcome: nil, ending: nil) # 7 + 10
    counted_visit(fan, restaurants(:bistrot), accompaniment: "speculoos", moderated: false) # en attente
    counted_visit(member("stop", "autre"), restaurants(:bistrot), accompaniment: "other")    # quelqu'un d'autre
    get account_path
    assert_select "#my-points [data-team]", 1
    assert_select "#my-points [data-team=stop] .score-value", "17"
    assert_select "#no-points", count: 0
    assert_select "#points a[href=?]", rules_path(anchor: "points")
  end

  test "la page de connexion dit à qui écrire, la même pour tous" do
    { "fr" => /Tu ne peux plus te connecter et tu veux supprimer ton compte/, "en" => /Can't sign in any more/ }.each do |locale, text|
      get sign_in_path, headers: { "Accept-Language" => locale }
      assert_select "#contact", text
      assert_select "#contact a[href='mailto:contact@k-fe.fr']"
    end
  end

  # Mot de passe

  test "changer de mot de passe : cette connexion continue avec un autre jeton, les autres se ferment" do
    elsewhere = UserSession.start(users(:alice))
    others = UserSession.start(users(:bob))
    sign_in_as users(:alice)
    before = session[:user_session]

    change_password
    assert_redirected_to account_path
    assert_equal users(:alice), signed_in_user
    [ before, elsewhere ].each { |token| assert_nil UserSession.resume(token) }
    assert_equal 1, users(:alice).user_sessions.count
    assert UserSession.resume(others)

    follow_redirect!
    assert_select ".flash-notice", "Ton mot de passe a changé. Tes autres connexions sont fermées."
    delete sign_out_path
    sign_in_as users(:alice), password: NEW_PASSWORD
    assert_not users(:alice).reload.authenticate(FIXTURE_PASSWORD)
  end

  test "un lien de mot de passe oublié déjà reçu ne sert plus" do
    token = users(:alice).generate_token_for(:password_reset)
    sign_in_as users(:alice)
    change_password
    assert_nil User.find_by_token_for(:password_reset, token)
  end

  test "mauvais mot de passe actuel : rien ne change, aucune connexion ne se ferme" do
    UserSession.start(users(:alice))
    sign_in_as users(:alice)
    { "fr" => "Ce n'est pas ton mot de passe actuel.", "en" => "This is not your current password." }.each do |locale, message|
      assert_nothing_changed(users(:alice)) do
        [ "mauvais", "", "#{FIXTURE_PASSWORD}#{"x" * 72}", [ FIXTURE_PASSWORD ], { a: FIXTURE_PASSWORD } ].each do |wrong|
          change_password(current: wrong, headers: { "Accept-Language" => locale })
          assert_response :unprocessable_entity
          assert_equal [ message ], css_select("main [role=alert]").map(&:text)
          assert_select "#password input[aria-invalid=true][aria-describedby=password-challenge-error][autofocus]", count: 1
          assert_select "input[type=password][value]", count: 0
        end
      end
    end
    assert_equal users(:alice), signed_in_user
  end

  test "nouveau mot de passe trop court, trop long, vide ou mal confirmé" do
    sign_in_as users(:alice)
    assert_nothing_changed(users(:alice)) do
      [ [ "court", "court" ], [ "x" * 73, "x" * 73 ], [ "", "" ], [ NEW_PASSWORD, "autre-chose" ], [ NEW_PASSWORD, "" ] ].each do |password, confirmation|
        change_password(password: password, confirmation: confirmation)
        assert_response :unprocessable_entity
        assert_select "#password [role=alert] li", count: 1
        assert_select "#team [role=alert]", count: 0
      end
    end
  end

  test "seul son propre mot de passe change, et rien d'autre" do
    sign_in_as users(:alice)
    assert_no_changes -> { users(:bob).reload.attributes } do
      patch account_password_path, params: { id: users(:bob).id, user_id: users(:bob).id,
        user: { id: users(:bob).id, email: "bob@example.com", admin: true, password_challenge: FIXTURE_PASSWORD, password: NEW_PASSWORD, password_confirmation: NEW_PASSWORD } }
    end
    assert_redirected_to account_path
    assert_not users(:alice).reload.admin?
    assert_equal "alice@example.com", users(:alice).email
  end

  test "un compte d'avant les équipes change aussi de mot de passe" do
    users(:alice).update_columns(team: nil, team_chosen_at: nil)
    sign_in_as users(:alice)
    change_password
    assert_redirected_to account_path
  end

  test "une erreur d'équipe ne se montre que dans la partie équipe" do
    sign_in_as users(:alice)
    patch team_path, params: { user: { team: "love" } }
    assert_response :unprocessable_entity
    assert_select "#team [role=alert]", count: 1
    assert_select "#password [role=alert]", count: 0
  end

  # Autres connexions

  test "fermer les autres connexions : la page les compte, une copie du cookie ne vaut plus rien" do
    sign_in_as users(:alice)
    get account_path
    assert_select "#other-sessions", "Aucune autre connexion n'est ouverte."

    others = Array.new(2) { UserSession.start(users(:alice)) }
    bob = UserSession.start(users(:bob))
    copy = session[:user_session]
    get account_path
    assert_select "#other-sessions", /Tu as 2 autres connexions ouvertes/

    delete account_other_sessions_path
    assert_redirected_to account_path
    assert_equal users(:alice), signed_in_user
    [ copy, *others ].each { |token| assert_nil UserSession.resume(token) }
    assert UserSession.resume(bob)
    follow_redirect!
    assert_select "#other-sessions", "Aucune autre connexion n'est ouverte."
  end

  # Limites

  test "les essais du mot de passe comptent ensemble, par compte, quel que soit le réseau" do
    with_rate_limit_store do
      freeze_time do
        sign_in_as users(:alice)
        10.times do |n|
          n.even? ? change_password(current: "mauvais", headers: from(n)) : delete_account("mauvais", headers: from(n))
          assert_response :unprocessable_entity
        end
        assert_nothing_changed(users(:alice)) do
          change_password(headers: from(20))
          assert_response :too_many_requests
          delete_account(headers: from(21))
          assert_response :too_many_requests
        end

        delete sign_out_path
        sign_in_as users(:bob)
        change_password(current: "mauvais")
        assert_response :unprocessable_entity
        delete sign_out_path

        travel 61.minutes
        sign_in_as users(:alice)
        change_password
        assert_redirected_to account_path
      end
    end
  end

  test "les essais du mot de passe ont aussi une limite par jour" do
    with_rate_limit_store(step: 5) do
      sign_in_as users(:alice)
      freeze_time do
        6.times do
          delete_account("mauvais")
          assert_response :unprocessable_entity
          travel 61.minutes
        end
        delete_account
        assert_response :too_many_requests
        assert User.exists?(users(:alice).id)
      end
    end
  end

  test "un nouveau mot de passe, d'ici ou par e-mail, remet les essais à zéro" do
    with_rate_limit_store(step: 5) do
      sign_in_as users(:alice)
      change_password(current: "mauvais")
      change_password
      assert_redirected_to account_path
      2.times { delete_account("mauvais") }
      assert_response :unprocessable_entity
      delete_account("mauvais")
      assert_response :too_many_requests

      delete sign_out_path
      patch new_password_path, params: { token: users(:alice).reload.generate_token_for(:password_reset), user: { password: FIXTURE_PASSWORD, password_confirmation: FIXTURE_PASSWORD } }
      sign_in_as users(:alice)
      delete_account("mauvais")
      assert_response :unprocessable_entity
    end
  end

  test "fermer les autres connexions a aussi une limite" do
    with_rate_limit_store(step: 10) do
      sign_in_as users(:alice)
      delete account_other_sessions_path
      assert_redirected_to account_path
      delete account_other_sessions_path
      assert_response :too_many_requests
    end
  end

  test "paramètres mal formés : 400" do
    sign_in_as users(:alice)
    [ {}, { user: "x" }, { user: [ "x" ] }, { user: { autre: "x" } }, { user: { password_challenge: "a\0" } } ].each do |params|
      [ [ :patch, account_password_path ], [ :delete, account_deletion_path ] ].each do |method, path|
        assert_nothing_changed(users(:alice)) { send(method, path, params: params) }
        assert_response :bad_request, [ path, params ].inspect
      end
    end
  end

  private

  def change_password(current: FIXTURE_PASSWORD, password: NEW_PASSWORD, confirmation: password, headers: {})
    patch account_password_path, params: { user: { password_challenge: current, password: password, password_confirmation: confirmation } }, headers: headers
  end

  def delete_account(password = FIXTURE_PASSWORD, headers: {})
    delete account_deletion_path, params: { user: { password_challenge: password } }, headers: headers
  end

  def meanwhile(event, &)
    with_method(UserSession, :mark_as_used, event, &)
  end

  def assert_back_to_sign_in
    assert_redirected_to sign_in_path
    assert_equal I18n.t("auth.please_sign_in"), flash[:alert]
    assert_nil session[:user_session]
  end

  def from(number)
    { "REMOTE_ADDR" => "198.51.100.#{number + 1}" }
  end

  def assert_nothing_changed(user, &)
    assert_no_changes -> { [ user.reload.password_digest, user.team, user.user_sessions.ids.sort, User.count, Visit.count ] }, &
  end

  def with_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    yield
  ensure
    ActionController::Base.allow_forgery_protection = false
  end
end
