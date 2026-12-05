# Limites des visites sans compte, par réseau (adresse IPv4, ou /64 IPv6 : client_network), et
# en IPv6 aussi par site (/48 : client_site), qui regroupe tous les réseaux d'un abonné, parfois
# de plusieurs. L'adresse n'est jamais écrite : les clés du cache sont une empreinte HMAC du
# réseau, avec un secret tiré de secret_key_base, qui expire avec la limite. Sans le secret, on
# ne retrouve pas l'adresse en essayant toutes les adresses IPv4.
#
# - ATTEMPTS_PER_HOUR envois par heure, réussis ou non (rate_limit de VisitsController) : chaque
#   photo envoyée se décode, ce qui coûte. SITE_ATTEMPTS_PER_HOUR par site.
# - VISITS_PER_HOUR visites enregistrées par heure, et une seule par restaurant et par jour
#   (jour de Paris, Visit.today) ; par site, SITE_VISITS_PER_HOUR et SITE_VISITS_PER_RESTAURANT.
#   Une place est réservée avant l'enregistrement, et rendue si la visite n'est pas enregistrée.
# - Visites en attente de modération, par réseau et par site : Visit::MAX_PENDING_GUESTS_PER_NETWORK
#   et MAX_PENDING_GUESTS_PER_SITE, avec les empreintes gardées sur la visite jusqu'à sa modération.
#
# Les compteurs sont dans Rails.cache (Solid Cache en production), comme ceux de rate_limit.
module GuestLimits
  extend ActiveSupport::Concern

  ATTEMPTS_PER_HOUR = 10
  VISITS_PER_HOUR = 3
  SITE_ATTEMPTS_PER_HOUR = 30
  SITE_VISITS_PER_HOUR = 10
  SITE_VISITS_PER_RESTAURANT = 3

  private

  def guest_network_key
    guest_digest(client_network)
  end

  # En IPv4, le site est le réseau : la même empreinte.
  def guest_site_key
    guest_digest(client_site)
  end

  # Une adresse IPv6 : son site compte à part, même quand le /64 est le premier du /48 (même
  # écriture que le /48).
  def guest_ipv6_site?
    client_site.include?(":")
  end

  # Réserve une place pour une visite sans compte dans ce restaurant : nil, ou la raison du
  # refus (clé de visits.guest). Une place refusée rend aussitôt celles déjà prises.
  def reserve_guest_visit(restaurant)
    @guest_reserved = []
    guest_counters(restaurant).each do |key, limit, expires_in, refusal|
      count = cache_store.increment(key, 1, expires_in: expires_in)
      @guest_reserved << [ key, expires_in ]
      next unless count.to_i > limit

      release_guest_visit
      return refusal
    end
    nil
  rescue StandardError
    release_guest_visit
    raise
  end

  # La visite n'a pas été enregistrée : ses places sont rendues. Avec la durée de la limite :
  # si le compteur a expiré entre-temps, celui que crée la restitution expire lui aussi.
  def release_guest_visit
    Array(@guest_reserved).each { |key, expires_in| cache_store.increment(key, -1, expires_in: expires_in) }
    @guest_reserved = []
  end

  # [clé, limite, durée, refus] de chaque compteur. Le jour est dans les clés : le lendemain,
  # d'autres clés.
  def guest_counters(restaurant)
    day = "#{Visit.today.iso8601}:#{restaurant.id}"
    counters = [
      [ "guest-visits:day:#{day}:#{guest_network_key}", 1, 1.day, :already_today ],
      [ "guest-visits:hour:#{guest_network_key}", VISITS_PER_HOUR, 1.hour, :too_many ]
    ]
    return counters unless guest_ipv6_site?

    counters + [
      [ "guest-visits:site-day:#{day}:#{guest_site_key}", SITE_VISITS_PER_RESTAURANT, 1.day, :network_busy ],
      [ "guest-visits:site-hour:#{guest_site_key}", SITE_VISITS_PER_HOUR, 1.hour, :network_busy ]
    ]
  end

  def guest_digest(network)
    OpenSSL::HMAC.hexdigest("SHA256", guest_limits_secret, network).first(32)
  end

  def guest_limits_secret
    Rails.application.key_generator.generate_key("visits/guest-limits", 32)
  end
end
