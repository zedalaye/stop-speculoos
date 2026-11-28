class CreateVisits < ActiveRecord::Migration[8.1]
  def change
    create_table :visits do |t|
      t.references :user, null: false, foreign_key: true
      t.references :restaurant, null: false, foreign_key: true
      t.boolean :has_speculoos, null: false
      t.text :comment, limit: 1000
      t.boolean :moderated, default: false, null: false

      t.timestamps
    end

    add_index :visits, [ :restaurant_id, :created_at ]
  end
end
