module PagesHelper
  # Durées fixées chez l'hébergement, chez AWS et dans l'outil de suivi, hors du code : l'application ne peut pas les
  # lire. Écrites ici seulement : si un réglage change là-bas, changer la valeur ici (page
  # « Données personnelles »). Les autres durées de cette page sont lues dans le code.
  HOSTING_RETENTION = {
    server_logs: 30.days,      # journaux du serveur (adresse IP, pages vues)
    database_backups: 30.days, # sauvegardes de la base
    monitoring: 30.days,       # erreurs, durées et journaux techniques dans l'outil de suivi
    monitoring_backups: 30.days # puis dans ses sauvegardes, en plus
  }.freeze

  # Adresses IP des limites d'essais (rate_limit, dans Solid Cache). config/cache.yml ne fixe
  # pas max_age : c'est la valeur par défaut de la gem, recopiée ici. L'effacement suit les
  # écritures, d'où « parfois un peu plus ». Si max_age est fixé un jour, le lire ou le
  # reporter ici ; un test le rappelle.
  RATE_LIMIT_IP_RETENTION = 2.weeks

  # Messages reçus à l'adresse de contact : au plus.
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

  # Une case du barème : « 1 + 4 = 5 », « 1 − 1 = 0 ».
  def rules_formula(team, accompaniment)
    visit, bonus = Scoring::POINTS[:visit], Scoring::POINTS[:biscuit].fetch(team).fetch(accompaniment)
    "#{visit} #{bonus.negative? ? "−" : "+"} #{bonus.abs} = #{points_value(visit + bonus)}"
  end

  # Le biscuit qui coûte à une équipe (le −1 assumé), s'il y en a un.
  def rules_penalty
    Scoring::TEAMS.each do |team|
      Scoring::POINTS[:biscuit].fetch(team).each { |accompaniment, points| return [ team, accompaniment, points ] if points.negative? }
    end
    nil
  end

  # Exemple : une visite qui a tout, chez Stop (le meilleur biscuit), et une visite sans bonus
  # avec un speculoos chez Love.
  def rules_example
    stop = Scoring.visit_points(team: "stop", accompaniment: Scoring.best_biscuit("stop"), answered: Scoring::QUESTIONS.size, comment_length: Scoring::POINTS[:comment_min_length])
    love = Scoring.visit_points(team: "love", accompaniment: "speculoos")
    { stop_points: points_value(stop), love_points: points_value(love), stop_served: t("visits.accompaniments.#{Scoring.best_biscuit("stop")}").downcase }
  end
end
