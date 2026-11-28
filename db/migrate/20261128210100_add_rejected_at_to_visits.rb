# Une visite refusée est conservée (son auteur peut la corriger) mais sort de la
# file de modération.
class AddRejectedAtToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :rejected_at, :datetime
  end
end
