# Prévient au démarrage, dans les logs, si la production ne peut pas envoyer
# d'e-mails (voir ApplicationMailer::DELIVERY_ENV). N'empêche pas le démarrage
# ni assets:precompile : l'erreur bloquante n'arrive qu'à l'envoi.
Rails.application.config.after_initialize do
  next unless Rails.env.production?
  next if ENV["SECRET_KEY_BASE_DUMMY"].present? # assets:precompile

  missing = ApplicationMailer.missing_delivery_env
  if missing.any?
    Rails.logger.warn("[mailer] Variables manquantes : #{missing.join(', ')}. Aucun e-mail ne partira.")
  end
end
