# Points v2 et visites sans compte.
#
# - user_id devient facultatif : une visite sans compte n'a pas d'auteur, seulement l'équipe
#   choisie dans le formulaire (contrainte visits_team_without_user).
# - visited_on : le jour de la visite, à l'heure de Paris. Une seule visite par compte,
#   restaurant et jour (index unique partiel ; les visites sans compte n'y sont pas). Valeur
#   par défaut calculée par PostgreSQL : l'ancienne version de l'application, qui tourne
#   pendant le déploiement, l'a sans le savoir. L'existant prend le jour de sa création ;
#   s'il y en avait déjà plusieurs le même jour, seule la plus récente le garde, les autres
#   restent sans jour et ne rapportent pas de points.
# - answer_scale : l'échelle des réponses aux questions de soin. 1 : l'ancienne (« Pas
#   vraiment » à « Énormément »), gardée telle quelle ; 2 : par rapport à ce qu'on attendait.
#   Valeur par défaut 1 en base : l'ancienne version écrit encore l'ancienne échelle pendant
#   le déploiement ; la nouvelle écrit 2 (Visit).
#
# Réversible tant qu'aucune visite sans compte n'existe (la colonne user_id redevient
# obligatoire : les supprimer avant de revenir en arrière).
class AddPointsV2ToVisits < ActiveRecord::Migration[8.1]
  TODAY = "(CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Paris')::date".freeze

  def up
    change_column_null :visits, :user_id, true
    add_check_constraint :visits, "user_id IS NOT NULL OR team IS NOT NULL", name: "visits_team_without_user"

    add_column :visits, :visited_on, :date
    add_column :visits, :answer_scale, :integer, limit: 2, default: 1, null: false

    # La dernière de chaque compte, restaurant et jour prend le jour ; les autres restent vides.
    day = "(created_at AT TIME ZONE 'UTC' AT TIME ZONE 'Europe/Paris')::date"
    dated = exec_update(<<~SQL)
      UPDATE visits SET visited_on = latest.day
      FROM (
        SELECT DISTINCT ON (user_id, restaurant_id, #{day}) id, #{day} AS day
        FROM visits
        ORDER BY user_id, restaurant_id, #{day}, created_at DESC, id DESC
      ) latest
      WHERE visits.id = latest.id
    SQL
    say "#{dated} visite(s) datée(s), #{select_value("SELECT COUNT(*) FROM visits WHERE visited_on IS NULL")} sans jour (plusieurs le même jour)."

    # Dans la même transaction : l'ancienne version n'écrit qu'après, avec le jour.
    change_column_default :visits, :visited_on, from: nil, to: -> { TODAY }

    add_index :visits, [ :user_id, :restaurant_id, :visited_on ], unique: true, where: "user_id IS NOT NULL AND visited_on IS NOT NULL",
      name: "index_visits_one_per_user_restaurant_and_day"
  end

  def down
    remove_index :visits, name: "index_visits_one_per_user_restaurant_and_day"
    remove_column :visits, :answer_scale
    remove_column :visits, :visited_on
    remove_check_constraint :visits, name: "visits_team_without_user"
    change_column_null :visits, :user_id, false
  end
end
