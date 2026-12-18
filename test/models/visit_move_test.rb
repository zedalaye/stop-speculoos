require "test_helper"

class VisitMoveTest < ActiveSupport::TestCase
  setup do
    @target = restaurants(:nouveau)
    @source = restaurants(:en_attente)
    @admin = users(:diane)
  end

  test "une visite ajoutée au doublon pendant la fusion : rien n'est fait, elle n'est pas supprimée avec lui" do
    seen = counted_visit(users(:bob), @source, moderated: false)
    late = nil
    original = VisitMove.instance_method(:lock_restaurants)
    added = -> { late = counted_visit(users(:alice), @source, moderated: false) }
    with_method(VisitMove, :lock_restaurants, ->(*others) { added.call; original.bind_call(self, *others) }) do
      assert_equal :changed, VisitMove.new(@target, admin: @admin).merge(@source, version: @source.review_version)
    end
    assert Restaurant.exists?(@source.id)
    assert_equal [ @source, @source ], [ seen, late ].map { |visit| visit.reload.restaurant }
    assert_equal 0, ModerationAction.count
  end

  test "une visite du même jour enregistrée à l'instant dans le restaurant d'arrivée : conflit, rien n'est fait" do
    visit = counted_visit(users(:bob), @source, moderated: false)
    move = VisitMove.new(@target, admin: @admin)
    same_day = -> { counted_visit(users(:bob), @target) }
    with_method(VisitMove, :conflicting, ->(*) { same_day.call; [] }) do
      assert_equal :conflict, move.move(visit, version: visit.review_version)
    end
    assert_equal [ visit ], move.conflicts
    assert_equal @source, visit.reload.restaurant
    assert_equal 0, ModerationAction.count
  end
end
