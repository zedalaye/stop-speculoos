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

  test "même refus pour un compte inconnu, non activé ou un mauvais mot de passe" do
    responses = %w[inconnu@example.com carole@example.com alice@example.com].map do |email|
      post sign_in_path, params: { email: email, password: "peu importe" }
      assert_nil session[:user_id]
      [ response.status, flash[:alert], response.body.gsub(/name="csrf-token" content="[^"]*"/, "").gsub(/(nonce|csp-nonce" content)="[^"]*"/, "") ]
    end
    assert_equal 422, responses.first.first
    assert_equal 1, responses.uniq.size
  end

  test "autant de mots de passe hachés que le compte existe, soit activé ou non" do
    hashes = %w[inconnu@example.com carole@example.com alice@example.com].map do |email|
      count_password_hashes { post sign_in_path, params: { email: email, password: "peu importe" } }
    end
    assert_equal [ 1, 1, 1 ], hashes
  end

  test "un compte activé sans mot de passe ne s'ouvre pas" do
    users(:alice).update_columns(password_digest: nil)
    [ "", "peu importe" ].each do |password|
      post sign_in_path, params: { email: "alice@example.com", password: password }
      assert_response :unprocessable_entity
      assert_nil session[:user_id]
    end
  end

  test "paramètres mal formés : refus ordinaire" do
    [ { email: [ "alice@example.com" ], password: FIXTURE_PASSWORD },
      { email: { a: "alice@example.com" }, password: FIXTURE_PASSWORD },
      { email: "alice@example.com", password: [ FIXTURE_PASSWORD ] },
      { email: "ali\0ce", password: "\0" },
      {} ].each do |params|
      post sign_in_path, params: params
      assert_response :unprocessable_entity
      assert_nil session[:user_id]
    end
  end

  test "la session est renouvelée à la connexion" do
    get visits_path
    before = session.id.to_s
    sign_in_as users(:alice)
    assert_not_equal before, session.id.to_s
    assert_nil session[:return_to]
  end

  test "rien ne reste en session après la déconnexion" do
    sign_in_as users(:alice)
    before = session.id.to_s
    delete sign_out_path
    assert_not_equal before, session.id.to_s
    assert_empty session.to_hash.except("session_id", "flash")
  end

  test "un changement de mot de passe ferme les sessions ouvertes" do
    sign_in_as users(:alice)
    get visits_path
    assert_response :success

    users(:alice).update!(password: "tout-nouveau")
    get visits_path
    assert_redirected_to sign_in_path
  end

  test "après connexion, retour à la page demandée, une seule fois" do
    get new_restaurant_visit_path(restaurants(:bistrot), depuis: "carte")
    assert_redirected_to sign_in_path
    sign_in_as users(:alice)
    assert_redirected_to new_restaurant_visit_path(restaurants(:bistrot), depuis: "carte")

    delete sign_out_path
    sign_in_as users(:alice)
    assert_redirected_to root_path
  end

  test "pas de retour vers un autre site, une action ou un fragment de page" do
    [ -> { get visits_path(x: "a" * 600) },
      -> { get sign_in_path(return_to: "https://exemple.test/") },
      -> { post sign_in_path, params: { email: "x", password: "x", return_to: "//exemple.test" } },
      -> { post restaurant_visits_path(restaurants(:bistrot)) },
      -> { get new_restaurant_path, headers: { "Turbo-Frame" => "modal" } } ].each do |request|
      request.call
      sign_in_as users(:alice)
      assert_redirected_to root_path
      delete sign_out_path
    end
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

  test "seule une adresse locale sert de page de retour" do
    %w[/ /visits /restaurants/1/visits/new?depuis=carte].each { |path| assert_match Authentication::LOCAL_PATH, path }
    [ "", "visits", "//exemple.test", "/\\exemple.test", "/a\\b", "https://exemple.test", "/a\n", "/a\nb", "/#{'a' * 501}" ].each do |path|
      assert_no_match Authentication::LOCAL_PATH, path
    end

    get "//visits"
    sign_in_as users(:alice)
    assert_redirected_to visits_path
  end

  private

  def count_password_hashes
    count = 0
    engine = BCrypt::Engine.singleton_class
    original = BCrypt::Engine.method(:hash_secret)
    engine.define_method(:hash_secret) { |*args| count += 1; original.call(*args) }
    yield
    count
  ensure
    engine.define_method(:hash_secret, original)
  end
end
