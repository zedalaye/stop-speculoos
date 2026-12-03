require "test_helper"
require Rails.root.join("db/migrate/20261202100000_add_google_place_id_and_region_to_restaurants")

class AddGooglePlaceIdAndRegionToRestaurantsTest < ActiveSupport::TestCase
  teardown { Restaurant.reset_column_information }

  test "aller-retour : l'existant reçoit sa région, sans toucher aux autres colonnes" do
    corse = Restaurant.create!(name: "U Pescadori", address: "10 Cours Napoléon, 20000 Ajaccio, France", latitude: 41.9, longitude: 8.7)
    abroad = Restaurant.create!(name: "Zur Post", address: "Hauptstraße 1, 10115 Berlin, Deutschland", latitude: 52.5, longitude: 13.4)
    Restaurant.update_all(region: nil)
    before = untouched

    migrate(:down)
    assert_not Restaurant.column_names.include?("region")
    assert_not Restaurant.column_names.include?("google_place_id")
    assert_not ActiveRecord::Base.connection.index_exists?(:restaurants, :google_place_id)
    assert_equal before, untouched

    messages = migrate(:up)
    regions = Restaurant.pluck(:id, :region).to_h
    assert_equal "corse", regions[corse.id]
    assert_nil regions[abroad.id]
    assert_equal "auvergne-rhone-alpes", regions[restaurants(:petit_cafe).id]
    assert_equal "ile-de-france", regions[restaurants(:bistrot).id]
    assert_equal "nouvelle-aquitaine", regions[restaurants(:brasserie).id]
    assert_equal "occitanie", regions[restaurants(:en_attente).id]
    assert_equal before, untouched
    assert Restaurant.where(google_place_id: nil).count == Restaurant.count
    assert ActiveRecord::Base.connection.index_exists?(:restaurants, :google_place_id, unique: true, where: "(google_place_id IS NOT NULL)")
    assert_match(/6 restaurant\(s\) avec une région, 1 sans\./, messages)
  end

  test "l'ancienne version de l'application peut encore ajouter un restaurant" do
    columns = Restaurant.column_names - %w[id google_place_id region compact_name]
    id = Restaurant.connection.select_value("INSERT INTO restaurants (#{columns.join(", ")}) SELECT #{columns.join(", ")} FROM restaurants WHERE id = #{restaurants(:nouveau).id} RETURNING id")
    assert_equal [ nil, nil ], Restaurant.find(id).values_at(:google_place_id, :region)
  end

  private

  def migrate(direction)
    capture_io { AddGooglePlaceIdAndRegionToRestaurants.new.migrate(direction) }.join.tap { Restaurant.reset_column_information }
  end

  def untouched
    Restaurant.order(:id).map { |restaurant| restaurant.attributes.except("region", "google_place_id") }
  end
end
