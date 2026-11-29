# Vide : jamais modifiée depuis sa dernière validation.
class AddRevisedAfterApprovalAtToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :revised_after_approval_at, :datetime
  end
end
