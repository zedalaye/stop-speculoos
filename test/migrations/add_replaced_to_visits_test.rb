require "test_helper"
require Rails.root.join("db/migrate/20261130100000_add_replaced_to_visits")

class AddReplacedToVisitsTest < ActiveSupport::TestCase
  setup { @alice, @place = users(:alice), restaurants(:nouveau) }

  teardown { Visit.reset_column_information }

  test "l'existant suit la même règle, aller-retour, sans toucher aux autres colonnes" do
    # La plus récente est validée, modifiée depuis, refusée après validation, ou jamais validée.
    cases = { validated: true, revised: true, rejected: true, pending: false, refused: false }
    pairs = cases.keys.index_with do |name|
      user = member("stop", name.to_s)
      [ 2, 1 ].map { |days| counted_visit(user, @place, created_at: days.days.ago, moderated: days == 2) }
    end
    newest = pairs.transform_values(&:last)
    newest.values_at(:validated, :revised, :rejected).each do |visit|
      visit.approve!
      ModerationAction.record!("approve", visit, admin: users(:diane))
    end
    assert newest[:revised].revise({ comment: "Précision" })
    newest[:rejected].reject!
    newest[:refused].reject!
    ModerationAction.record!("reject", newest[:refused], admin: users(:diane))
    elsewhere = counted_visit(User.find_by!(username: "validated"), restaurants(:bistrot), created_at: 3.days.ago)

    expected = pairs.to_h { |name, (old, _)| [ old.id, cases[name] ] }
    before = untouched
    assert_equal expected, Visit.where(id: expected.keys).pluck(:id, :replaced).to_h

    migrate(:down)
    assert_not Visit.column_names.include?("replaced")
    assert_equal before, untouched

    messages = migrate(:up)
    assert_equal expected, Visit.where(id: expected.keys).pluck(:id, :replaced).to_h
    assert_not Visit.where(id: [ elsewhere, *newest.values ]).exists?(replaced: true)
    assert_equal before, untouched
    assert_match(/\d+ visite\(s\) remplacée\(s\)/, messages)
  end

  test "l'ancienne version de l'application peut encore ajouter une visite" do
    columns = Visit.column_names - %w[id replaced visited_on answer_scale] # colonnes venues après
    visit = counted_visit(@alice, @place, created_at: 3.days.ago)
    id = Visit.connection.select_value("INSERT INTO visits (#{columns.join(", ")}) SELECT #{columns.join(", ")} FROM visits WHERE id = #{visit.id} RETURNING id")
    assert_equal false, Visit.find(id).replaced
  end

  private

  def migrate(direction)
    capture_io { AddReplacedToVisits.new.migrate(direction) }.join.tap { Visit.reset_column_information }
  end

  def untouched
    Visit.order(:id).map { |visit| visit.attributes.except("replaced") }
  end
end
