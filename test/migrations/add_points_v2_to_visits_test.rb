require "test_helper"
require Rails.root.join("db/migrate/20261205100000_add_points_v2_to_visits")

class AddPointsV2ToVisitsTest < ActiveSupport::TestCase
  setup { @alice, @place = users(:alice), restaurants(:nouveau) }

  teardown { Visit.reset_column_information }

  NEW_COLUMNS = %w[visited_on answer_scale].freeze

  test "l'existant prend le jour de Paris ; plusieurs le même jour, seule la dernière le garde ; aller-retour" do
    noon = Time.utc(2026, 11, 20, 11)
    single = counted_visit(@alice, @place, created_at: noon)
    late = counted_visit(@alice, restaurants(:bistrot), created_at: Time.utc(2026, 11, 20, 23, 30)) # 0 h 30 à Paris, le 21
    other = counted_visit(users(:bob), @place, created_at: noon)
    before = untouched

    migrate(:down)
    assert_empty NEW_COLUMNS & Visit.column_names
    assert_equal before, untouched
    # Avant les points v2, deux visites le même jour au même restaurant étaient possibles.
    columns = Visit.column_names - %w[id]
    earlier, latest = [ 1, 2 ].map do |hours|
      Visit.connection.select_value(<<~SQL)
        INSERT INTO visits (#{columns.join(", ")})
        SELECT #{columns.map { |column| column == "created_at" ? "created_at + interval '#{hours} hours'" : column }.join(", ")} FROM visits WHERE id = #{single.id}
        RETURNING id
      SQL
    end

    messages = migrate(:up)
    days = Visit.where(id: [ single, late, other, earlier, latest ]).pluck(:id, :visited_on).to_h
    assert_equal({ single.id => nil, earlier.to_i => nil, latest.to_i => Date.new(2026, 11, 20),
                   late.id => Date.new(2026, 11, 21), other.id => Date.new(2026, 11, 20) }, days)
    assert_equal [ 1 ], Visit.where(id: days.keys).distinct.pluck(:answer_scale)
    assert_equal before, untouched.select { |attributes| before.any? { |kept| kept["id"] == attributes["id"] } }
    assert_match(/#{Visit.where.not(visited_on: nil).count} visite\(s\) datée\(s\), #{Visit.where(visited_on: nil).count} sans jour/, messages)
    assert Visit.connection.index_exists?(:visits, [ :user_id, :restaurant_id, :visited_on ], unique: true)
  end

  test "l'ancienne version de l'application ajoute encore une visite, datée du jour et sur l'ancienne échelle" do
    columns = Visit.column_names - %w[id replaced] - NEW_COLUMNS
    visit = counted_visit(@alice, @place, created_at: 3.days.ago)
    insert = "INSERT INTO visits (#{columns.join(", ")}) SELECT #{columns.join(", ")} FROM visits WHERE id = #{visit.id} RETURNING id"
    copy = Visit.find(Visit.connection.select_value(insert))
    assert_equal [ Visit.today, 1, false ], copy.values_at(:visited_on, :answer_scale, :replaced)

    # Une seconde le même jour : refusée par la base.
    assert_raises(ActiveRecord::RecordNotUnique) do
      Visit.transaction(requires_new: true) { Visit.connection.execute(insert) }
    end
  end

  test "une visite sans compte a une équipe ; le retour en arrière demande qu'il n'y en ait plus" do
    assert_raises(ActiveRecord::StatementInvalid) do
      Visit.transaction(requires_new: true) { Visit.insert_all!([ { restaurant_id: @place.id, accompaniment: "nothing", created_at: Time.current, updated_at: Time.current } ]) }
    end

    guest_visit("love", @place)
    assert_raises(ActiveRecord::NotNullViolation) do
      Visit.transaction(requires_new: true) { migrate(:down) }
    end
  ensure
    Visit.reset_column_information
  end

  private

  def migrate(direction)
    capture_io { AddPointsV2ToVisits.new.migrate(direction) }.join.tap { Visit.reset_column_information }
  end

  def untouched
    Visit.order(:id).map { |visit| visit.attributes.except(*NEW_COLUMNS) }
  end
end
