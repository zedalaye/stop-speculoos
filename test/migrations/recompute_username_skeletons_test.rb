require "test_helper"
require Rails.root.join("db/migrate/20261129200100_recompute_username_skeletons")

class RecomputeUsernameSkeletonsTest < ActiveSupport::TestCase
  # Squelettes d'avant.
  setup { User.where.not(username: nil).find_each { |user| user.update_columns(username_skeleton: user.username) } }

  test "recalcule tous les squelettes comme l'application" do
    migrate(:up)
    assert_equal User.where.not(username: nil).map { |user| [ user.id, Username.skeleton(user.username) ] }.sort, User.where.not(username: nil).pluck(:id, :username_skeleton).sort
    assert_nil users(:carole).reload.username_skeleton
  end

  test "des comptes qui se ressemblent désormais ne bloquent rien, et sont comptés sans être nommés" do
    # Le nouveau squelette du premier est l'ancien du deuxième.
    first, second, third = [ %w[pierre pierre], %w[plerre plerre], [ "p1.erre", "perre" ] ].map do |username, skeleton|
      member("stop", "p#{User.count}x").tap { |user| user.update_columns(username: username, username_skeleton: skeleton) }
    end
    dotted = member("love", "dotted").tap { |user| user.update_columns(username: "k-fe.fr", username_skeleton: "kfefr") }
    before = untouched

    messages = migrate(:up)
    assert_equal [ "plerre", nil, nil, "kfefr" ], [ first, second, third, dotted ].map { |user| user.reload.username_skeleton }
    assert_equal before, untouched
    assert_match(/2 compte\(s\)/, messages)
    assert_no_match(/erre|k-fe/, messages)

    # Aucun compte n'est bloqué, et leurs sosies restent refusés.
    assert [ first, second, third, dotted ].all? { |user| user.update(password: "tout-nouveau") }
    assert_not User.new(email: "x@example.com", username: "pl-erre").valid?

    migrate(:down)
    assert_equal [ "pierre", "plerre", nil ], [ first, second, third ].map { |user| user.reload.username_skeleton }
    assert_equal before, untouched
    migrate(:up)
    assert_equal "plerre", first.reload.username_skeleton
  end

  private

  def migrate(direction)
    capture_io { RecomputeUsernameSkeletons.new.migrate(direction) }.join
  end

  def untouched
    User.order(:id).map { |user| user.attributes.except("username_skeleton", "password_digest", "updated_at") }
  end
end
