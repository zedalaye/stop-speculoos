# Vide : les admins n'ont pas encore été prévenus de ce signalement.
class AddAlertedAtToPhotoReports < ActiveRecord::Migration[8.1]
  def change
    add_column :photo_reports, :alerted_at, :datetime
  end
end
