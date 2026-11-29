# Renvois en modération après un refus, comptés à partir d'ici : 0 pour les visites existantes.
class AddResubmissionsToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :resubmissions, :integer, limit: 2, default: 0, null: false
  end
end
