# Signalements en attente : un par photo, quel que soit le nombre de personnes.
class CreatePhotoReports < ActiveRecord::Migration[8.1]
  def change
    create_table :photo_reports do |t|
      t.references :photo, null: false, index: { unique: true }, foreign_key: { to_table: :active_storage_attachments, on_delete: :cascade }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.datetime :created_at, null: false
    end
  end
end
