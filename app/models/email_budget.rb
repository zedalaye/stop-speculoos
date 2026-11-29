# Nombre d'e-mails que le site accepte d'envoyer par heure et par jour, pour tout le monde.
# L'inscription et le mot de passe oublié ont chacun le leur : l'une ne peut pas priver
# l'autre d'e-mails. Réglable par variable d'environnement (.env.example).
class EmailBudget
  def self.sign_up
    new("inscription", 1.hour => setting(ENV["SIGN_UP_EMAILS_PER_HOUR"], 30), 1.day => setting(ENV["SIGN_UP_EMAILS_PER_DAY"], 50))
  end

  def self.password_reset
    new("mot de passe oublié", 1.hour => setting(ENV["PASSWORD_RESET_EMAILS_PER_HOUR"], 15), 1.day => setting(ENV["PASSWORD_RESET_EMAILS_PER_DAY"], 30))
  end

  # Nombre entier positif, ou la valeur par défaut.
  def self.setting(value, default)
    number = Integer(value.to_s, 10, exception: false)
    number&.positive? ? number : default
  end
  private_class_method :setting

  # limits : nombre d'e-mails par durée, de la plus courte à la plus longue.
  def initialize(name, limits)
    @name = name
    @limits = limits
  end

  # Compte un e-mail ; faux s'il ne doit pas partir.
  def spend
    @limits.all? { |period, limit| within?(period, limit) }
  end

  private

  # Une seule alerte par période, quand la limite est dépassée. Sans cache, rien n'est
  # compté, comme pour rate_limit.
  def within?(period, limit)
    count = Rails.cache.increment("email-budget:#{@name.parameterize}:#{period.to_i}", 1, expires_in: period)
    Rails.logger.warn("[e-mails] ALERTE plafond atteint (#{@name}, #{period.inspect}) : plus d'envoi jusqu'à la fin de la période.") if count == limit + 1
    count.nil? || count <= limit
  end
end
