require "test_helper"

class ModerationActionTest < ActiveSupport::TestCase
  test "une ligne dit qui, quoi, sur quel objet et quand, sans texte libre" do
    freeze_time do
      line = ModerationAction.record!("approve", visits(:petit_cafe_bob), admin: users(:diane)).reload
      assert_equal [ users(:diane), "approve", visits(:petit_cafe_bob), Time.current ], [ line.admin, line.action, line.subject, line.created_at ]
    end
    assert_equal %w[action admin_id created_at id subject_id subject_type], ModerationAction.column_names.sort
    assert_raises(ActiveRecord::RecordInvalid) { ModerationAction.record!("un texte", visits(:petit_cafe_bob)) }
  end

  test "une ligne ne se modifie pas" do
    line = ModerationAction.record!("grant", users(:alice))
    assert_raises(ActiveRecord::ReadOnlyRecord) { line.update!(action: "revoke") }
    assert_raises(ActiveRecord::ReadOnlyRecord) { line.destroy! }
  end

  test "le journal survit à la suppression de l'objet et de l'admin" do
    visit = visits(:petit_cafe_bob)
    line = ModerationAction.record!("reject", visit, admin: users(:diane))
    ids = [ users(:diane).id, "Visit", visit.id ]
    visit.destroy!
    users(:diane).destroy!

    assert_equal ids, line.reload.values_at(:admin_id, :subject_type, :subject_id)
    assert_nil line.admin
    assert_nil line.subject
  end

  test "effacé au bout d'un an, par une tâche quotidienne" do
    old, recent = [ 366.days.ago, 364.days.ago ].map { |date| travel_to(date) { ModerationAction.record!("grant", users(:alice)) } }
    task = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production").fetch("purge_moderation_actions")
    assert_match(/\Aevery day at /, task.fetch("schedule"))
    eval task.fetch("command") # rubocop:disable Security/Eval
    assert_equal [ recent ], ModerationAction.all
    assert_not ModerationAction.exists?(old.id)
  end
end
