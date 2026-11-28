require "test_helper"

class RateLimitsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup { @ip = "198.51.100.1" }

  test "connexion : 10 essais par réseau en 3 minutes" do
    with_rate_limit_store do
      freeze_time do
        assert_limited_to(10) { |n| sign_in_attempt("inconnu#{n}@example.com") }

        post sign_in_path, params: { email: "alice@example.com", password: FIXTURE_PASSWORD }, headers: from(@ip)
        assert_response :too_many_requests
        assert_nil session[:user_id]
        assert_select "[role=alert]", I18n.t("errors.too_many_requests.message")

        @ip = "198.51.100.2"
        sign_in_attempt("inconnu@example.com")
        assert_response :unprocessable_entity
      end

      travel 4.minutes do
        @ip = "198.51.100.1"
        sign_in_attempt("inconnu@example.com")
        assert_response :unprocessable_entity
      end
    end
  end

  test "connexion : 20 essais par adresse e-mail et par heure, même depuis plusieurs réseaux" do
    %w[alice@example.com inconnu@example.com carole@example.com].each do |email|
      with_rate_limit_store do
        assert_limited_to(20) do |n|
          @ip = "198.51.100.#{n}"
          sign_in_attempt(n.even? ? email : " #{email.upcase} ")
        end
      end
    end
  end

  test "les adresses d'un même réseau IPv6 comptent ensemble" do
    with_rate_limit_store do
      assert_limited_to(10) do |n|
        @ip = "2001:db8:1:2::#{n}"
        sign_in_attempt("inconnu#{n}@example.com")
      end
      @ip = "2001:db8:1:3::1"
      sign_in_attempt("inconnu@example.com")
      assert_response :unprocessable_entity
    end
  end

  test "inscription : 10 par réseau et par heure" do
    with_rate_limit_store do
      assert_limited_to(10) { |n| sign_up("dora#{n}@example.com") }
      assert_enqueued_jobs 10, only: SignUpJob
    end
  end

  test "inscription : 3 par adresse e-mail et par heure, que le compte existe ou non" do
    %w[alice@example.com carole@example.com dora@example.com].each do |email|
      with_rate_limit_store do
        assert_limited_to(3) do |n|
          @ip = "198.51.100.#{n}"
          sign_up(email)
        end
      end
    end
    assert_enqueued_jobs 9, only: SignUpJob
  end

  test "mot de passe oublié : 10 par réseau et par heure" do
    with_rate_limit_store do
      assert_limited_to(10) { |n| ask_password_reset("inconnu#{n}@example.com") }
    end
  end

  test "mot de passe oublié : 3 par adresse e-mail et par heure, que le compte existe ou non" do
    %w[alice@example.com carole@example.com inconnu@example.com].each do |email|
      with_rate_limit_store do
        assert_limited_to(3) do |n|
          @ip = "198.51.100.#{n}"
          ask_password_reset(email)
        end
      end
    end
    assert_enqueued_jobs 9, only: PasswordResetJob
  end

  test "activation : 20 par réseau en 10 minutes" do
    token = users(:carole).generate_token_for(:activation)
    with_rate_limit_store do
      assert_limited_to(20) do |n|
        n.even? ? get(activate_path("faux"), headers: from(@ip)) : patch(activate_path(token), params: { user: { password: "x" } }, headers: from(@ip))
      end
    end
    assert_not users(:carole).reload.activated?
  end

  test "nouveau mot de passe : 20 par réseau en 10 minutes" do
    token = users(:alice).generate_token_for(:password_reset)
    with_rate_limit_store do
      assert_limited_to(20) do |n|
        n.even? ? get(edit_password_reset_path("faux"), headers: from(@ip)) : patch(password_reset_path(token), params: { user: { password: "x" } }, headers: from(@ip))
      end
    end
    assert users(:alice).reload.authenticate(FIXTURE_PASSWORD)
  end

  test "l'adresse e-mail n'apparaît pas dans les clés du cache" do
    keys = []
    store = ApplicationController.cache_store
    store.define_singleton_method(:increment) { |key, *, **| keys << key; nil }
    sign_in_attempt("alice@example.com")
    sign_up("alice@example.com")
    ask_password_reset("alice@example.com")
    assert_equal 6, keys.uniq.size
    assert_empty keys.grep(/alice/)
  ensure
    store.singleton_class.remove_method(:increment)
  end

  private

  def from(ip)
    { "REMOTE_ADDR" => ip }
  end

  def sign_in_attempt(email)
    post sign_in_path, params: { email: email, password: "mauvais" }, headers: from(@ip)
  end

  def sign_up(email)
    post sign_up_path, params: { user: { email: email } }, headers: from(@ip)
  end

  def ask_password_reset(email)
    post password_resets_path, params: { email: email }, headers: from(@ip)
  end

  def assert_limited_to(count)
    (1..count).each do |n|
      yield n
      assert_not_equal 429, response.status, "requête #{n}"
    end
    yield count + 1
    assert_response :too_many_requests
  end
end
