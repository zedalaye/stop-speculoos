require "test_helper"

class UserSessionTest < ActiveSupport::TestCase
  test "start renvoie un jeton dont seule l'empreinte est en base" do
    token = UserSession.start(users(:alice))
    assert_operator token.length, :>=, 32
    assert_not_includes UserSession.last.attributes.values, token
    assert_equal users(:alice), UserSession.resume(token).user
    assert_not_equal token, UserSession.start(users(:alice))
  end

  test "resume refuse un jeton inconnu, vide ou qui n'est pas du texte" do
    UserSession.start(users(:alice))
    [ nil, "", "inconnu", 1, [], {} ].each { |token| assert_nil UserSession.resume(token) }
    assert_nil UserSession.resume(UserSession.last.token_digest)
  end

  test "stop ne supprime que la connexion du jeton" do
    first, second = Array.new(2) { UserSession.start(users(:alice)) }
    UserSession.stop(first)
    UserSession.stop(nil)
    assert_nil UserSession.resume(first)
    assert UserSession.resume(second)
  end

  test "la dernière utilisation n'est écrite qu'une fois par heure" do
    token = UserSession.start(users(:alice))
    assert_no_changes(-> { UserSession.last.last_used_at }) { travel(30.minutes) { UserSession.resume(token) } }
    assert_changes(-> { UserSession.last.last_used_at }) { travel(61.minutes) { UserSession.resume(token) } }
  end

  test "expired : connexions trop anciennes ou inutilisées, purgées chaque jour" do
    active = UserSession.create!(user: users(:alice), token_digest: "a", last_used_at: 13.days.ago, created_at: 59.days.ago)
    idle = UserSession.create!(user: users(:alice), token_digest: "b", last_used_at: 15.days.ago, created_at: 20.days.ago)
    old = UserSession.create!(user: users(:alice), token_digest: "c", last_used_at: 1.minute.ago, created_at: 61.days.ago)
    assert_equal [ idle, old ], UserSession.expired.order(:id)

    schedule = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production")
    eval schedule.fetch("purge_expired_sessions").fetch("command") # rubocop:disable Security/Eval
    assert_equal [ active ], UserSession.all
  end

  test "supprimer un compte supprime ses connexions" do
    UserSession.start(users(:alice))
    users(:alice).destroy!
    assert_equal 0, UserSession.count
  end
end
