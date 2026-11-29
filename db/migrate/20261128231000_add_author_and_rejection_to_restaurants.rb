# Les restaurants déjà enregistrés n'ont pas d'auteur connu : tant qu'ils ne sont pas
# validés, seuls les admins les voient.
class AddAuthorAndRejectionToRestaurants < ActiveRecord::Migration[8.1]
  def change
    add_reference :restaurants, :user, null: true, foreign_key: { on_delete: :nullify }
    add_column :restaurants, :rejected_at, :datetime
  end
end
