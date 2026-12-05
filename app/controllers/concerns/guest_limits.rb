# Limites des visites sans compte, par réseau (adresse IPv4, ou /64 IPv6 : client_network).
# L'adresse n'est jamais écrite : les clés du cache sont une empreinte HMAC du réseau, avec
# un secret tiré de secret_key_base, qui expire avec la limite. Sans le secret, on ne
# retrouve pas l'adresse en essayant toutes les adresses IPv4.
#
# - ATTEMPTS_PER_HOUR envois par heure, réussis ou non (rate_limit de VisitsController) : chaque
#   photo envoyée se décode, ce qui coûte.
# - VISITS_PER_HOUR visites enregistrées par heure, et une seule par restaurant et par jour
#   (jour de Paris, Visit.today) : une place est réservée avant l'enregistrement, et rendue si
#   la visite est refusée par le formulaire.
#
# Les compteurs sont dans Rails.cache (Solid Cache en production), comme ceux de rate_limit.
module GuestLimits
  extend ActiveSupport::Concern

  ATTEMPTS_PER_HOUR = 10
  VISITS_PER_HOUR = 3

  private

  def guest_network_key
    OpenSSL::HMAC.hexdigest("SHA256", guest_limits_secret, client_network).first(32)
  end

  # Réserve une place pour une visite sans compte dans ce restaurant : nil, ou la raison du
  # refus (clé de visits.guest). Les compteurs dépassés sont rendus aussitôt.
  def reserve_guest_visit(restaurant)
    day = cache_store.increment(guest_day_key(restaurant), 1, expires_in: 1.day)
    return release(guest_day_key(restaurant)) && :already_today if day.to_i > 1

    hour = cache_store.increment(guest_hour_key, 1, expires_in: 1.hour)
    return release(guest_hour_key, guest_day_key(restaurant)) && :too_many if hour.to_i > VISITS_PER_HOUR

    nil
  end

  # La visite n'a pas été enregistrée : ses places sont rendues.
  def release_guest_visit(restaurant)
    release(guest_hour_key, guest_day_key(restaurant))
  end

  def release(*keys)
    keys.each { |key| cache_store.increment(key, -1) }
    true
  end

  def guest_hour_key
    "guest-visits:hour:#{guest_network_key}"
  end

  # Le jour est dans la clé : le lendemain, une autre clé.
  def guest_day_key(restaurant)
    "guest-visits:day:#{Visit.today.iso8601}:#{restaurant.id}:#{guest_network_key}"
  end

  def guest_limits_secret
    Rails.application.key_generator.generate_key("visits/guest-limits", 32)
  end
end
