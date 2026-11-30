module PagesHelper
  # Durées fixées chez l'hébergement et chez AWS, hors du code : l'application ne peut pas les
  # lire. Écrites ici seulement : si un réglage change là-bas, changer la valeur ici (page
  # « Données personnelles »). Les autres durées de cette page sont lues dans le code.
  HOSTING_RETENTION = {
    server_logs: 30.days,      # journaux du serveur (adresse IP, pages vues)
    database_backups: 30.days  # sauvegardes de la base
  }.freeze

  # Adresses IP des limites d'essais (rate_limit, dans Solid Cache). config/cache.yml ne fixe
  # pas max_age : c'est la valeur par défaut de la gem, recopiée ici. L'effacement suit les
  # écritures, d'où « parfois un peu plus ». Si max_age est fixé un jour, le lire ou le
  # reporter ici ; un test le rappelle.
  RATE_LIMIT_IP_RETENTION = 2.weeks

  # Messages reçus à l'adresse de contact : au plus. Valeur provisoire, à confirmer.
  CONTACT_RETENTION = 1.year

  # « 14 jours », « 1 an » : une durée du code, dans la langue de la page.
  def legal_duration(duration)
    duration.parts.map { |unit, count| t("legal.durations.#{unit}", count: count) }.join(" ")
  end

  def contact_link
    mail_to ApplicationHelper::CONTACT_EMAIL, class: "link break-all"
  end

  # Chiffre des règles, lu dans le code : sans décimale inutile, au format de la langue.
  def rules_number(value)
    number_with_precision(value, precision: 1, strip_insignificant_zeros: true)
  end

  # Les noms des équipes, pour les textes qui les citent.
  def team_names
    Scoring::TEAMS.to_h { |team| [ team.to_sym, t("teams.names.#{team}") ] }
  end

  # Note d'une visite avec un speculoos et la meilleure réponse à chaque question.
  def rules_example_score(team)
    answers = Array.new(Scoring::QUESTIONS.size, Scoring::ANSWERS.size - 1)
    rules_number(Scoring.score(team:, accompaniment: "speculoos", accompaniment_rating: nil, answers:))
  end
end
