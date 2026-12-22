# Erreurs, performances, santé des versions et journaux envoyés à un suivi compatible Sentry,
# seulement si SENTRY_DSN est définie. Sans elle, rien n'est initialisé et rien n'est envoyé.
#
# Ne partent jamais : e-mail, texte des notes, mot de passe, jeton, cookie, en-têtes, IP,
# compte, corps des requêtes, arguments des jobs. Voir lib/error_tracking/scrub.rb. Rien pour
# le navigateur, ni profils.
require_relative "../../lib/error_tracking/setup"

if ENV["SENTRY_DSN"].present?
  begin
    ErrorTracking.start
  rescue StandardError => error
    # Sans le message, qui citerait l'adresse : l'application démarre sans suivi.
    Rails.logger.warn("[suivi] SENTRY_DSN inutilisable (#{error.class}) : rien n'est envoyé.")
  end
end
