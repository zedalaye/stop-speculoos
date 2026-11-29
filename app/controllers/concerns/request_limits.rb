# Clés et réponse communes aux limitations de débit (rate_limit de Rails). Les
# compteurs sont dans Rails.cache, partagé entre processus en production (Solid Cache).
module RequestLimits
  extend ActiveSupport::Concern

  private

  # Un abonné IPv6 dispose d'un /64 entier : on compte par réseau.
  def client_network(ipv6_prefix = 64)
    ip = IPAddr.new(request.remote_ip.to_s)
    ip = ip.native if ip.ipv4_mapped?
    ip.ipv6? ? ip.mask(ipv6_prefix).to_s : ip.to_s
  rescue IPAddr::Error
    request.remote_ip.to_s
  end

  # Le plus grand réseau IPv6 qu'un abonné peut avoir.
  def client_site
    client_network(48)
  end

  # Comme email_fingerprint, sans l'étiquette « +… » : la boîte où arrivent les e-mails. Pour
  # les limites seulement, jamais pour retrouver un compte.
  def mailbox_fingerprint(email)
    email_fingerprint(text_param(email).sub(/\A([^@+]+)\+[^@]*(?=@)/, '\1'))
  end

  # Une adresse e-mail depuis un réseau : ce qui vient d'ailleurs compte à part.
  def email_from_site(email)
    "#{email_fingerprint(email)}:#{client_site}"
  end

  def mailbox_from_site(email)
    "#{mailbox_fingerprint(email)}:#{client_site}"
  end

  # Empreinte de l'adresse saisie, que le compte existe ou non ; l'adresse
  # elle-même n'est pas gardée dans le cache.
  def email_fingerprint(email)
    Digest::SHA256.hexdigest(User.normalize_value_for(:email, text_param(email)))
  end

  # Oublie les essais du mot de passe d'un compte, qui vient d'en changer : à la connexion,
  # partout pour les limites par adresse, et depuis ce réseau pour l'autre ; sur « Mon
  # compte ». Clés de rate_limit, dans SessionsController et PasswordConfirmation.
  def clear_password_limits(user)
    email = user.email
    { "email-network" => email_from_site(email), "email-hour" => email_fingerprint(email), "email-day" => email_fingerprint(email) }.each do |name, by|
      cache_store.delete("rate-limit:sessions:#{name}:#{by}")
    end
    %w[hour day].each { |name| cache_store.delete("rate-limit:account-password:#{name}:#{user.id}") }
  end

  # texts : clé des textes à afficher.
  def too_many_requests(texts = "errors.too_many_requests")
    render "shared/too_many_requests", formats: :html, status: :too_many_requests, locals: { texts: texts }
  end
end
