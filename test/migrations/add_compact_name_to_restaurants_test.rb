require "test_helper"
require Rails.root.join("db/migrate/20261204100000_add_compact_name_to_restaurants")

class AddCompactNameToRestaurantsTest < ActiveSupport::TestCase
  INDEX = "index_restaurants_on_compact_name_trigram".freeze

  teardown { Restaurant.reset_column_information }

  test "aller-retour : l'existant reçoit son nom compacté et l'index trigramme" do
    Restaurant.create!(name: "Mamma Mia", address: "1 rue, 69001 Lyon", latitude: 45, longitude: 4)
    Restaurant.create!(name: "L'Œuf à la Coque", address: "9 rue, 42000 Saint-Étienne", latitude: 45, longitude: 4)
    before = untouched

    migrate(:down)
    assert_not Restaurant.column_names.include?("compact_name")
    assert_not index?
    assert_equal before, untouched

    migrate(:up)
    assert_equal %w[loeufalacoque mamamia], Restaurant.where(name: [ "Mamma Mia", "L'Œuf à la Coque" ]).pluck(:compact_name).sort
    assert_equal "lepetitcafe", restaurants(:petit_cafe).reload.compact_name
    assert_equal before, untouched
    assert index?, "index trigramme"
    assert ActiveRecord::Base.connection.select_value("SELECT 1 FROM pg_extension WHERE extname = 'pg_trgm'")
  end

  test "l'ancienne version de l'application, qui ignore la colonne, peut encore ajouter un restaurant" do
    columns = Restaurant.column_names - %w[id compact_name]
    id = Restaurant.connection.select_value("INSERT INTO restaurants (#{columns.join(", ")}) SELECT #{columns.join(", ")} FROM restaurants WHERE id = #{restaurants(:nouveau).id} RETURNING id")
    assert_equal "lenouveau", Restaurant.find(id).compact_name
  end

  private

  def migrate(direction)
    capture_io { AddCompactNameToRestaurants.new.migrate(direction) }.join.tap { Restaurant.reset_column_information }
  end

  def index?
    ActiveRecord::Base.connection.index_name_exists?(:restaurants, INDEX)
  end

  def untouched
    Restaurant.order(:id).map { |restaurant| restaurant.attributes.except("compact_name") }
  end
end
