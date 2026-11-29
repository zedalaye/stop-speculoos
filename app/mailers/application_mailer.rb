class ApplicationMailer < ActionMailer::Base
  # Variables d'environnement indispensables à l'envoi réel (SMTP de Resend,
  # config/environments/production.rb). Jamais lues en développement ni en test,
  # qui n'envoient pas de vrais e-mails (letter_opener_web et :test).
  DELIVERY_ENV = %w[RESEND_API_KEY MAILER_FROM APP_HOST].freeze

  class DeliveryNotConfigured < StandardError; end

  default from: -> { ENV.fetch("MAILER_FROM") { email_address_with_name("no-reply@example.com", I18n.t("app.name")) } }
  layout "mailer"

  before_action :ensure_delivery_configured

  # Noms des variables manquantes quand l'envoi passe par SMTP (production).
  def self.missing_delivery_env
    return [] unless delivery_method == :smtp

    DELIVERY_ENV.select { |name| ENV[name].blank? }
  end

  private

  def ensure_delivery_configured
    missing = self.class.missing_delivery_env
    return if missing.empty?

    raise DeliveryNotConfigured,
      "Envoi d'e-mails impossible : #{missing.join(', ')} absente(s). À définir dans Hatchbox (voir DEVELOPMENT.md, section Emails)."
  end
end
