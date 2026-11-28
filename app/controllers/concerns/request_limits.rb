# Clés et réponse communes aux limitations de débit (rate_limit de Rails). Les
# compteurs sont dans Rails.cache, partagé entre processus en production (Solid Cache).
module RequestLimits
  extend ActiveSupport::Concern

  private

  # Un abonné IPv6 dispose d'un /64 entier : on compte par réseau.
  def client_network
    ip = IPAddr.new(request.remote_ip.to_s)
    ip = ip.native if ip.ipv4_mapped?
    ip.ipv6? ? ip.mask(64).to_s : ip.to_s
  rescue IPAddr::Error
    request.remote_ip.to_s
  end

  # Empreinte de l'adresse saisie, que le compte existe ou non ; l'adresse
  # elle-même n'est pas gardée dans le cache.
  def email_fingerprint(email)
    Digest::SHA256.hexdigest(User.normalize_value_for(:email, text_param(email)))
  end

  def too_many_requests
    render "shared/too_many_requests", formats: :html, status: :too_many_requests
  end
end
