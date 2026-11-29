# Prévient les admins, par un seul e-mail, des photos signalées depuis le précédent. Lancé à
# chaque signalement, et régulièrement (config/recurring.yml) pour ceux de l'heure en cours.
class PhotoReportsAlertJob < ApplicationJob
  INTERVAL = 1.hour

  def perform
    reports = PhotoReport.where(alerted_at: nil)
    admins = User.activated.where(admin: true)
    return if reports.none? || admins.none? || alerted_recently?

    ids = reports.ids
    admins.each { |admin| AdminMailer.photo_reports(admin, ids.size).deliver_now }
    PhotoReport.where(id: ids).update_all(alerted_at: Time.current)
  rescue Net::ProtocolError => error
    # Le message du serveur d'envoi peut citer l'adresse.
    raise AccountEmailJob::DeliveryFailed, error.class.name, cause: nil
  end

  private

  def alerted_recently?
    count = Rails.cache.increment("photo-reports-alert", 1, expires_in: INTERVAL)
    count.present? && count > 1
  end
end
