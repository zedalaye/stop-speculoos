class CreateRestaurants < ActiveRecord::Migration[8.1]
  def change
    create_table :restaurants do |t|
      t.string :name, null: false
      t.text :address, null: false
      t.decimal :latitude, precision: 10, scale: 6
      t.decimal :longitude, precision: 10, scale: 6
      t.boolean :moderated, default: false, null: false

      t.timestamps
    end

    add_index :restaurants, [ :latitude, :longitude ]
  end
end
