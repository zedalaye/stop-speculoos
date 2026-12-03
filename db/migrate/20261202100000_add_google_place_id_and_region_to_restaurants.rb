# Identifiant Google du lieu (unique quand il existe) et région, déduite du code postal de
# l'adresse (Region). L'existant reçoit sa région ; aucune autre colonne ne change,
# updated_at compris, donc aucune décision de modération en cours n'est gênée. L'ancienne
# version de l'application, qui tourne pendant le déploiement, ignore les deux colonnes ; un
# restaurant qu'elle ajoute reçoit sa région à son prochain enregistrement (sa validation).
class AddGooglePlaceIdAndRegionToRestaurants < ActiveRecord::Migration[8.1]
  def up
    add_column :restaurants, :google_place_id, :string
    add_column :restaurants, :region, :string
    add_index :restaurants, :google_place_id, unique: true, where: "google_place_id IS NOT NULL"
    add_index :restaurants, :region

    regions = select_rows("SELECT id, address FROM restaurants").group_by { |_, address| Region.from_address(address) }
    regions.each do |region, rows|
      next unless region

      exec_update("UPDATE restaurants SET region = #{quote(region)} WHERE id IN (#{rows.map { |id, _| Integer(id) }.join(", ")})")
    end
    say "#{regions.except(nil).values.sum(&:size)} restaurant(s) avec une région, #{regions.fetch(nil, []).size} sans."
  end

  def down
    remove_index :restaurants, :region
    remove_index :restaurants, :google_place_id
    remove_column :restaurants, :region
    remove_column :restaurants, :google_place_id
  end
end
