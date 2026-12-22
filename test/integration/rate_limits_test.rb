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
        assert_nil signed_in_user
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

  test "connexion : essais comptés par adresse e-mail et par réseau, que le compte existe ou non" do
    %w[alice@example.com inconnu@example.com carole@example.com].each do |email|
      with_rate_limit_store do
        freeze_time do
          assert_limited_to(10) do |n|
            travel_to 4.minutes.from_now if n == 6 # sans atteindre la limite du réseau
            sign_in_attempt(n.even? ? email : " #{email.upcase} ")
          end
        end
      end
    end
  end

  test "connexion : les essais d'un réseau ne bloquent pas le compte depuis un autre" do
    with_rate_limit_store do
      3.times do # 30 essais en moins d'une heure
        10.times { sign_in_attempt("alice@example.com") }
        travel 4.minutes
      end
      @ip = "198.51.100.2"
      post sign_in_path, params: { email: "alice@example.com", password: FIXTURE_PASSWORD }, headers: from(@ip)
      assert_equal users(:alice), signed_in_user
    end
  end

  test "connexion : le réseau IPv6 d'une adresse e-mail est compté large" do
    with_rate_limit_store do
      assert_limited_to(10) do |n|
        @ip = "2001:db8:1:#{n}::1"
        sign_in_attempt("alice@example.com")
      end
      @ip = "2001:db8:2::1"
      sign_in_attempt("alice@example.com")
      assert_response :unprocessable_entity
    end
  end

  test "connexion : plafond par adresse e-mail, tous réseaux confondus, que le compte existe ou non" do
    %w[alice@example.com inconnu@example.com carole@example.com].each do |email|
      with_rate_limit_store(step: 10) do
        assert_limited_to(10) { |n| sign_in_from_network(n, email) }

        travel 61.minutes do
          sign_in_from_network(1, email)
          assert_response :unprocessable_entity
        end
      end
    end
  end

  test "connexion : plafond par adresse e-mail et par jour" do
    with_rate_limit_store(step: 10) do
      freeze_time do
        assert_limited_to(30) do |n|
          travel 61.minutes if n % 10 == 1 # sans atteindre le plafond de l'heure
          sign_in_from_network(n, "alice@example.com")
        end
        travel 23.hours
        sign_in_from_network(1, "alice@example.com")
        assert_response :unprocessable_entity
      end
    end
  end

  test "un nouveau mot de passe remet à zéro les essais de connexion" do
    # Depuis ce réseau, puis depuis beaucoup d'autres.
    [ ->(_) { sign_in_from_network(1, "alice@example.com") }, ->(n) { sign_in_from_network(n, "alice@example.com") } ].each do |attempt|
      with_rate_limit_store(step: 5) do
        freeze_time do
          (1..21).each(&attempt)
          assert_response :too_many_requests

          reset_password(users(:alice), "tout-nouveau")
          travel 4.minutes # limite du réseau, inchangée
          sign_in_from_network(1, "alice@example.com", "tout-nouveau")
          assert_equal users(:alice).reload, signed_in_user
          delete sign_out_path
        end
      end
    end
  end

  test "un mot de passe refusé ou un jeton invalide ne remet rien à zéro" do
    with_rate_limit_store(step: 10) do
      11.times { |n| sign_in_from_network(n, "alice@example.com") }
      patch new_password_path, params: { token: "x", user: { password: "tout-nouveau" } }
      patch new_password_path, params: { token: users(:alice).generate_token_for(:password_reset), user: { password: "x" } }
      sign_in_from_network(20, "alice@example.com")
      assert_response :too_many_requests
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

  test "inscription et mot de passe oublié : les étiquettes d'une adresse e-mail comptent ensemble" do
    with_rate_limit_store do
      assert_limited_to(3) do |n|
        @ip = "198.51.100.#{n}"
        sign_up([ "dora@example.com", "Dora+1@example.com", "dora+a+b@example.com", "dora+x@example.com" ][n - 1])
      end
      sign_up("dora@autre.example.com")
      assert_redirected_to root_path

      assert_limited_to(3) { |n| ask_password_reset("alice+#{n}@example.com") }
    end
  end

  test "une étiquette reste une autre adresse pour les comptes" do
    perform_enqueued_jobs { sign_up("alice+1@example.com") }
    assert User.exists?(email: "alice+1@example.com")
    post sign_in_path, params: { email: "alice+1@example.com", password: FIXTURE_PASSWORD }
    assert_nil signed_in_user
  end

  test "inscription et mot de passe oublié : un grand réseau IPv6 a aussi sa limite" do
    [ ->(n) { sign_up("dora#{n}@example.com") }, ->(n) { ask_password_reset("dora#{n}@example.com") } ].each do |request|
      with_rate_limit_store do
        with_env("SIGN_UP_EMAILS_PER_HOUR" => "1000", "SIGN_UP_EMAILS_PER_DAY" => "1000") do
          assert_limited_to(30) do |n|
            @ip = "2001:db8:1:#{n}::1"
            request.call(n)
          end
          @ip = "2001:db8:2::1"
          request.call(1000)
          assert_redirected_to root_path
        end
      end
    end
  end

  test "inscription : plafond pour tout le site, que le compte existe ou non" do
    with_rate_limit_store do
      with_env("SIGN_UP_EMAILS_PER_HOUR" => "2", "SIGN_UP_EMAILS_PER_DAY" => "3") do
        freeze_time do
          2.times { |n| sign_up_from_network(n, "dora#{n}@example.com") }
          assert_redirected_to root_path

          bodies = %w[dora@example.com carole@example.com alice@example.com].each_with_index.map do |email, n|
            sign_up_from_network(10 + n, email)
            assert_response :too_many_requests
            assert_select "[role=alert]", I18n.t("errors.too_many_sign_ups.message")
            css_select("main").to_s
          end
          assert_equal 1, bodies.uniq.size
          sign_up_from_network(20, "pas-un-email")
          assert_response :unprocessable_entity

          travel 61.minutes
          sign_up_from_network(1, "dora@example.com")
          assert_redirected_to root_path
          sign_up_from_network(1, "dora@example.com")
          assert_response :too_many_requests
        end
        assert_enqueued_jobs 3, only: SignUpJob
      end
    end
  end

  test "inscription : 20 par jour et par réseau, les autres réseaux gardent leur place" do
    with_rate_limit_store do
      freeze_time do
        assert_limited_to(20) do |n|
          travel 61.minutes if n % 10 == 1 # sans atteindre la limite de l'heure
          sign_up("dora#{n}@example.com")
        end
        assert_select "[role=alert]", I18n.t("errors.too_many_sign_ups.message")
        assert_enqueued_jobs 20, only: SignUpJob

        sign_up_from_network(2, "eve@example.com")
        assert_redirected_to root_path
        travel 24.hours
        sign_up_from_network(1, "dora@example.com")
        assert_redirected_to root_path
      end
    end
  end

  test "inscription : 20 par jour et par /64, 25 par /48" do
    with_rate_limit_store do
      freeze_time do
        20.times do |n|
          travel 61.minutes if n == 10
          @ip = "2001:db8:1:1::#{n + 1}"
          sign_up("dora#{n}@example.com")
          assert_redirected_to root_path
        end
        travel 61.minutes
        @ip = "2001:db8:1:1::99"
        sign_up("trop@example.com")
        assert_response :too_many_requests

        assert_limited_to(5) do |n|
          @ip = "2001:db8:1:#{n + 1}::1"
          sign_up("eve#{n}@example.com")
        end
        @ip = "2001:db8:2:1::1"
        sign_up("fay@example.com")
        assert_redirected_to root_path
      end
    end
  end

  test "une inscription refusée par une limite ne compte pas dans le plafond du site" do
    with_rate_limit_store do
      with_env("SIGN_UP_EMAILS_PER_HOUR" => "4") do
        10.times { sign_up("dora@example.com") }
        sign_up("pas-un-email")
        assert_response :too_many_requests
        sign_up_from_network(2, "eve@example.com")
        assert_redirected_to root_path
      end
    end
  end

  test "mot de passe oublié : sa part est réservée, et seuls les vrais envois comptent" do
    with_rate_limit_store do
      with_env("SIGN_UP_EMAILS_PER_HOUR" => "1", "PASSWORD_RESET_EMAILS_PER_HOUR" => "2") do
        2.times { |n| sign_up_from_network(n, "dora#{n}@example.com") }
        assert_response :too_many_requests

        sent = %w[inconnu@example.com carole@example.com alice@example.com bob@example.com diane@example.com].map.with_index do |email, n|
          @ip = "198.51.100.#{10 + n}"
          count = ActionMailer::Base.deliveries.size
          perform_enqueued_jobs(only: PasswordResetJob) { ask_password_reset(email) }
          assert_redirected_to root_path
          assert_equal I18n.t("auth.password_reset_email_sent"), flash[:notice]
          ActionMailer::Base.deliveries.size - count
        end
        assert_equal [ 0, 0, 1, 1, 0 ], sent
      end
    end
  end

  test "mot de passe oublié : 10 par réseau et par heure" do
    with_rate_limit_store do
      assert_limited_to(10) { |n| ask_password_reset("inconnu#{n}@example.com") }
    end
  end

  test "mot de passe oublié : demandes comptées par adresse e-mail et par réseau, que le compte existe ou non" do
    emails = %w[alice@example.com carole@example.com inconnu@example.com]
    emails.each do |email|
      with_rate_limit_store do
        assert_limited_to(3) do |n|
          @ip = "2001:db8:1:#{n}::1"
          ask_password_reset(email)
        end
        @ip = "198.51.100.1"
        ask_password_reset(email)
        assert_redirected_to root_path
      end
    end
    assert_enqueued_jobs 12, only: PasswordResetJob
  end

  test "mot de passe oublié : plafond par adresse e-mail sur la durée d'un lien, que le compte existe ou non" do
    %w[alice@example.com carole@example.com inconnu@example.com].each do |email|
      with_rate_limit_store do
        freeze_time do
          assert_limited_to(5) do |n|
            @ip = "198.51.100.#{n}"
            ask_password_reset(email)
          end
          travel User::PASSWORD_RESET_DELAY + 1.second
          ask_password_reset(email)
          assert_redirected_to root_path
        end
      end
    end
  end

  test "activation : 20 par réseau en 10 minutes" do
    token = users(:carole).generate_token_for(:activation)
    with_rate_limit_store do
      assert_limited_to(20) do |n|
        n.even? ? get(activate_path, headers: from(@ip)) : patch(activate_path, params: { token: token, user: { password: "x" } }, headers: from(@ip))
      end
    end
    assert_not users(:carole).reload.activated?
  end

  test "nouveau mot de passe : 20 par réseau en 10 minutes" do
    token = users(:alice).generate_token_for(:password_reset)
    with_rate_limit_store do
      assert_limited_to(20) do |n|
        n.even? ? get(new_password_path, headers: from(@ip)) : patch(new_password_path, params: { token: token, user: { password: "x" } }, headers: from(@ip))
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
    assert_operator keys.uniq.size, :>, 6
    assert_empty keys.grep(/alice/)
  ensure
    store.singleton_class.remove_method(:increment)
  end

  private

  def from(ip)
    { "REMOTE_ADDR" => ip }
  end

  def sign_in_attempt(email, password = "mauvais")
    post sign_in_path, params: { email: email, password: password }, headers: from(@ip)
  end

  def sign_in_from_network(number, email, password = "mauvais")
    @ip = "198.51.100.#{number}"
    sign_in_attempt(email, password)
  end

  def reset_password(user, password)
    patch new_password_path, params: { token: user.generate_token_for(:password_reset), user: { password: password, password_confirmation: password } }, headers: from(@ip)
    assert_redirected_to sign_in_path
  end

  def sign_up(email)
    post sign_up_path, params: { user: { email: email, age_confirmed: "1" } }, headers: from(@ip)
  end

  def sign_up_from_network(number, email)
    @ip = "198.51.100.#{number}"
    sign_up(email)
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
