# Journal des décisions d'admin. Sans clé étrangère : il survit à la suppression de l'objet et
# de l'admin. admin_id vide : tâche lancée sur le serveur.
class CreateModerationActions < ActiveRecord::Migration[8.1]
  def change
    create_table :moderation_actions do |t|
      t.bigint :admin_id
      t.string :action, null: false
      t.string :subject_type, null: false
      t.bigint :subject_id, null: false
      t.datetime :created_at, null: false, index: true
      t.index [ :subject_type, :subject_id ]
    end
  end
end
