# Nombre d'e-mails que le site accepte d'envoyer par heure et par jour, pour tout le monde.
# L'inscription et le mot de passe oublié ont chacun le leur : l'une ne peut pas priver
# l'autre d'e-mails. Réglable par variable d'environnement (.env.example).
class EmailBudget
  # Part des inscriptions d'une journée pour un même réseau (IPv4 ou /64 IPv6), et pour un même
  # site IPv6 (/48) : 20 et 25 avec le plafond par défaut de 50. Assez pour une salle ou un
  # marché qui partagent une connexion, et il en reste pour les autres.
  SIGN_UP_NETWORK_SHARE = 0.4
  SIGN_UP_SITE_SHARE = 0.5

  # Compte une inscription, pour son réseau, son site, puis tout le site web ; faux si l'e-mail
  # ne doit pas partir. Refusée par une limite, elle ne compte pas dans les suivantes.
  def self.spend_sign_up(network:, site:)
    per_day = sign_up_per_day
    [
      new("inscription, un réseau", { 1.day => (per_day * SIGN_UP_NETWORK_SHARE).ceil }, key: network),
      new("inscription, un site IPv6", { 1.day => (per_day * SIGN_UP_SITE_SHARE).ceil }, key: site),
      sign_up
    ].all?(&:spend)
  end

  def self.sign_up
    new("inscription", { 1.hour => setting(ENV["SIGN_UP_EMAILS_PER_HOUR"], 30), 1.day => sign_up_per_day })
  end

  def self.sign_up_per_day
    setting(ENV["SIGN_UP_EMAILS_PER_DAY"], 50)
  end
  private_class_method :sign_up_per_day

  def self.password_reset
    new("mot de passe oublié", { 1.hour => setting(ENV["PASSWORD_RESET_EMAILS_PER_HOUR"], 15), 1.day => setting(ENV["PASSWORD_RESET_EMAILS_PER_DAY"], 30) })
  end

  # Nombre entier positif, ou la valeur par défaut.
  def self.setting(value, default)
    number = Integer(value.to_s, 10, exception: false)
    number&.positive? ? number : default
  end
  private_class_method :setting

  # limits : nombre d'e-mails par durée, de la plus courte à la plus longue. key : ce qui est
  # compté à part (un réseau), jamais écrit dans les journaux ; sans elle, tout le site.
  def initialize(name, limits, key: nil)
    @name = name
    @limits = limits
    @key = key
  end

  # Compte un e-mail ; faux s'il ne doit pas partir.
  def spend
    @limits.all? { |period, limit| within?(period, limit) }
  end

  private

  # Une seule alerte par période, quand la limite est dépassée. Sans cache, rien n'est
  # compté, comme pour rate_limit.
  def within?(period, limit)
    count = Rails.cache.increment([ "email-budget", @name.parameterize, period.to_i, @key ].compact.join(":"), 1, expires_in: period)
    Rails.logger.warn("[e-mails] ALERTE plafond atteint (#{@name}, #{period.inspect}) : plus d'envoi jusqu'à la fin de la période.") if count == limit + 1
    count.nil? || count <= limit
  end
end
