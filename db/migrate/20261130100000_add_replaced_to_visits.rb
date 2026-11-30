# Vrai : une visite plus récente de la même personne dans le même restaurant a été validée, et
# celle-ci ne compte plus jamais. L'existant suit la même règle : est connue comme ayant été
# validée une visite qui l'est, qui a été modifiée depuis, ou que le journal donne comme validée.
# Aucune autre colonne ne change, updated_at compris. L'ancienne version de l'application, qui
# tourne pendant la migration, ignore la colonne ; ce qu'elle valide après est rattrapé par Visit.
class AddReplacedToVisits < ActiveRecord::Migration[8.1]
  def up
    add_column :visits, :replaced, :boolean, default: false, null: false

    replaced = exec_update(<<~SQL)
      UPDATE visits SET replaced = TRUE
      WHERE EXISTS (
        SELECT 1 FROM visits newer
        WHERE newer.user_id = visits.user_id AND newer.restaurant_id = visits.restaurant_id
          AND (newer.created_at, newer.id) > (visits.created_at, visits.id)
          AND (newer.moderated OR newer.revised_after_approval_at IS NOT NULL OR EXISTS (
            SELECT 1 FROM moderation_actions
            WHERE subject_type = 'Visit' AND subject_id = newer.id AND action = 'approve'))
      )
    SQL
    say "#{replaced} visite(s) remplacée(s)."
  end

  def down
    remove_column :visits, :replaced
  end
end
