require "test_helper"

class ApplicationMailerTest < ActionMailer::TestCase
  DELIVERY_ENV = ApplicationMailer::DELIVERY_ENV

  setup do
    @saved_env = ENV.to_h.slice(*DELIVERY_ENV)
    DELIVERY_ENV.each { |name| ENV.delete(name) }
  end

  teardown do
    DELIVERY_ENV.each { |name| ENV.delete(name) }
    @saved_env.each { |name, value| ENV[name] = value }
  end

  test "en test, aucun vrai e-mail : livraison :test, sans variable requise" do
    assert_equal :test, ActionMailer::Base.delivery_method
    assert_empty ApplicationMailer.missing_delivery_env

    assert_emails 1 do
      UserMailer.activation(users(:carole)).deliver_now
    end
  end

  test "l'expéditeur vient de MAILER_FROM" do
    ENV["MAILER_FROM"] = "Expéditeur <bonjour@exemple.test>"
    mail = UserMailer.activation(users(:carole))
    assert_equal [ "bonjour@exemple.test" ], mail.from
    assert_equal "Expéditeur <bonjour@exemple.test>", mail[:from].value
  end

  test "sans MAILER_FROM hors production, expéditeur factice en example.com" do
    mail = UserMailer.activation(users(:carole))
    assert_equal [ "no-reply@example.com" ], mail.from
    assert_equal [ "Un p’tit café\u00a0?" ], mail[:from].display_names
  end

  test "en SMTP, une variable manquante bloque l'envoi avec un message explicite" do
    with_smtp_delivery do
      ENV["MAILER_FROM"] = "bonjour@exemple.test"

      error = assert_raises(ApplicationMailer::DeliveryNotConfigured) do
        UserMailer.activation(users(:carole)).message
      end
      assert_match "RESEND_API_KEY, APP_HOST", error.message
      assert_match "Hatchbox", error.message
    end
  end

  test "en SMTP, avec toutes les variables, le message se construit (sans être envoyé)" do
    with_smtp_delivery do
      ENV["RESEND_API_KEY"] = "cle-factice-pour-les-tests"
      ENV["MAILER_FROM"] = "bonjour@exemple.test"
      ENV["APP_HOST"] = "exemple.test"

      assert_empty ApplicationMailer.missing_delivery_env
      message = UserMailer.password_reset(users(:alice)).message
      assert_equal [ "alice@example.com" ], message.to
      assert_no_match "cle-factice", message.to_s
    end
  end

  private

  # Bascule les mailers en SMTP le temps du bloc, sans jamais livrer : les tests
  # appellent .message, qui construit l'e-mail sans contacter le serveur.
  def with_smtp_delivery
    previous = ActionMailer::Base.delivery_method
    ActionMailer::Base.delivery_method = :smtp
    yield
  ensure
    ActionMailer::Base.delivery_method = previous
  end
end
