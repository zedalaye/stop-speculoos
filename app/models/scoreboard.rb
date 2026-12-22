# Les points des équipes, recalculés depuis les visites : aucun compteur stocké, seuls les
# totaux du grand match restent une minute en cache (global). Une visite rapporte à l'équipe
# de son auteur (Visit.earning, barème de Scoring), et chaque compte rapporte la bienvenue une
# fois, à l'équipe de sa première visite qui rapporte. Une requête pour les visites, une pour la bienvenue.
class Scoreboard
  TREND_PERIOD = 7.days

  GLOBAL_KEY = "scoreboard/global/1"
  GLOBAL_FRESHNESS = 1.minute

  # Le grand match : les totaux des deux équipes, et ceux des TREND_PERIOD derniers jours.
  # Gardés GLOBAL_FRESHNESS en cache, et oubliés à chaque décision d'admin (ModerationAction) :
  # une visite validée compte aussitôt.
  def self.global
    totals, recent = Rails.cache.fetch(GLOBAL_KEY, expires_in: GLOBAL_FRESHNESS, race_condition_ttl: 10.seconds) do
      [ tally(Visit.earning), tally(Visit.earning, since: TREND_PERIOD.ago) ]
    end
    new(totals, recent)
  end

  def self.forget_global
    Rails.cache.delete(GLOBAL_KEY)
  end

  # Ce qu'un compte a rapporté, par équipe (une personne peut avoir changé d'équipe).
  def self.for_user(user)
    new(tally(Visit.earning.where(user_id: user.id)))
  end

  # Points par équipe (tally) : tous, et ceux des derniers jours s'il y a une tendance.
  def initialize(totals, recent = nil)
    @totals = totals
    @recent = recent
  end

  # Total d'une équipe (peut être négatif).
  def total(team)
    @totals.fetch(team, 0)
  end

  # Points gagnés pendant les derniers jours (visites de ces jours-là).
  def recent(team)
    @recent&.fetch(team, 0) || 0
  end

  # Les équipes qui ont reçu des points (même s'ils s'annulent).
  def teams
    Scoring::TEAMS & @totals.keys
  end

  def started?
    @totals.any?
  end

  def trend?
    !@recent.nil?
  end

  # Équipe en tête, "draw" à égalité.
  def leader
    stop, love = total("stop"), total("love")
    return "draw" if stop == love

    stop > love ? "stop" : "love"
  end

  def gap
    (total("stop") - total("love")).abs
  end

  # Points par équipe : les visites (groupées par ce qui fait leurs points), puis la bienvenue.
  def self.tally(visits, since: nil)
    totals = Hash.new(0)
    recent = since ? visits.where(created_at: since..) : visits
    visit_groups(recent).each do |(team, guest, accompaniment, answered, comment_length), count|
      totals[team] += count * Scoring.visit_points(team:, accompaniment:, guest:, answered:, comment_length:)
    end
    welcomes(visits, since:).each { |team, count| totals[team] += count * Scoring::POINTS[:welcome] }
    totals
  end

  # Les visites qui rapportent autant, ensemble : la base ne renvoie que des groupes. Les
  # réponses et l'avis écrit ne comptent que jusqu'à leur seuil.
  def self.visit_groups(visits)
    answered = Arel::Nodes::NamedFunction.new("num_nonnulls", Scoring::QUESTIONS.map { |question| Visit.arel_table[question] })
    capped = ->(value, cap) { Arel::Nodes::NamedFunction.new("LEAST", [ value, Arel::Nodes.build_quoted(cap) ]) }
    comment_length = Arel::Nodes::NamedFunction.new("COALESCE", [ Arel::Nodes::NamedFunction.new("char_length", [ Visit.arel_table[:comment] ]), Arel::Nodes.build_quoted(0) ])

    visits.group(:team, Arel.sql("visits.user_id IS NULL"), :accompaniment,
      capped.(answered, Scoring::POINTS[:answers_min]), capped.(comment_length, Scoring::POINTS[:comment_min_length])).count
  end

  # Comptes qui ont au moins une visite qui rapporte, par équipe de la première ; avec since,
  # seulement ceux dont la première est de ces jours-là.
  def self.welcomes(visits, since: nil)
    firsts = visits.with_account.select("DISTINCT ON (visits.user_id) visits.user_id, visits.team, visits.created_at")
      .reorder("visits.user_id", "visits.created_at", "visits.id")
    found = Visit.unscoped.from(firsts, :visits)
    found = found.where(created_at: since..) if since
    found.group(:team).count
  end
  private_class_method :visit_groups, :welcomes
end
