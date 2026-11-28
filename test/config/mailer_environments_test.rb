require "test_helper"
require "open3"

# Vérifie la configuration Action Mailer de chaque environnement en démarrant
# l'application dans un sous-processus. Aucun e-mail n'est envoyé et la clé
# utilisée est factice : la CI n'a pas (et ne doit pas avoir) la vraie clé.
class MailerEnvironmentsTest < ActiveSupport::TestCase
  parallelize(workers: 1)

  FAKE_KEY = "cle-factice-pour-les-tests".freeze

  SCRIPT = <<~RUBY.freeze
    settings = ActionMailer::Base.smtp_settings
    puts({
      delivery_method: ActionMailer::Base.delivery_method,
      raise_delivery_errors: ActionMailer::Base.raise_delivery_errors,
      url_host: ActionMailer::Base.default_url_options[:host],
      address: settings[:address],
      port: settings[:port],
      tls: settings[:tls],
      user_name: settings[:user_name],
      password_from_env: settings[:password].present? && settings[:password] == ENV["RESEND_API_KEY"],
      mailer_log_level: ActionMailer::Base.logger.level,
      missing: ApplicationMailer.missing_delivery_env
    }.to_json)
  RUBY

  test "production : SMTP de Resend, clé et hôte lus dans l'environnement" do
    config = boot("production", "RESEND_API_KEY" => FAKE_KEY, "MAILER_FROM" => "bonjour@exemple.test", "APP_HOST" => "exemple.test")

    assert_equal "smtp", config["delivery_method"]
    assert config["raise_delivery_errors"]
    assert_equal "exemple.test", config["url_host"]
    assert_equal "smtp.resend.com", config["address"]
    assert_equal 465, config["port"]
    assert config["tls"]
    assert_equal "resend", config["user_name"]
    assert config["password_from_env"], "le mot de passe SMTP doit venir de RESEND_API_KEY"
    assert_empty config["missing"]
  end

  test "production : jamais le contenu des e-mails dans les logs, même en debug" do
    config = boot("production", "RAILS_LOG_LEVEL" => "debug")
    assert_equal Logger::INFO, config["mailer_log_level"]
  end

  test "production sans variables : l'application démarre et signale ce qui manque" do
    config = boot("production")
    assert_equal %w[RESEND_API_KEY MAILER_FROM APP_HOST], config["missing"]
  end

  test "développement : letter_opener_web, jamais de SMTP" do
    config = boot("development", "RESEND_API_KEY" => FAKE_KEY)
    assert_equal "letter_opener_web", config["delivery_method"]
    assert_empty config["missing"]
  end

  private

  def boot(rails_env, env = {})
    full_env = {
      "RAILS_ENV" => rails_env,
      "SECRET_KEY_BASE_DUMMY" => "1",
      "RESEND_API_KEY" => nil, "MAILER_FROM" => nil, "APP_HOST" => nil
    }.merge(env)
    output, status = Open3.capture2e(full_env, Rails.root.join("bin/rails").to_s, "runner", SCRIPT, chdir: Rails.root.to_s)
    assert status.success?, "bin/rails runner (#{rails_env}) a échoué :\n#{output}"
    JSON.parse(output.lines.last)
  end
end
