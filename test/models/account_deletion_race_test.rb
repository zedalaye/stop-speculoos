require "test_helper"

# Supprimer un compte pendant autre chose : de vraies requêtes simultanées, chacune avec sa
# connexion. Dans les deux ordres, rien ne reste du compte et personne n'est bloqué.
class AccountDeletionRaceTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  self.use_transactional_tests = false

  setup { @alice = users(:alice) }

  # Les fixtures sont rechargées avant le test suivant ; pas le reste.
  teardown do
    [ PhotoReport, UserSession, ModerationAction ].each(&:delete_all)
    ActiveStorage::Attachment.where(record_type: "Visit").delete_all
    perform_enqueued_jobs { ActiveStorage::Blob.unattached.ids.each { |id| PurgePhotoJob.perform_later(id) } }
    assert_empty ActiveStorage::Blob.all
  end

  test "pendant l'envoi d'une visite, et pendant l'ajout d'une photo" do
    require_vips
    existing = visits(:petit_cafe_alice)
    existing.update_columns(enthusiasm: 1, welcome: 1, ending: 1, accompaniment: "nothing")
    both_orders(
      -> { User.find(@alice.id).visits.new(restaurant: restaurants(:nouveau), **rated).submit(new_photos: [ upload ]) },
      -> { Visit.find(existing.id).revise({}, new_photos: [ upload ]) }
    )
    assert_gone
    2.times { perform_enqueued_jobs } # PurgePhotoJob, puis les variantes
    assert_empty ActiveStorage::Blob.all, "photos envoyées entre-temps"
  end

  test "pendant une décision, un retrait de photo, une suppression de la visite" do
    visit = visits(:petit_cafe_alice)
    photos = Array.new(2) { add_photo_record(visit) }
    both_orders(
      -> { visit_locked(visit) { |record| record.approve!; ModerationAction.record!("approve", record, admin: users(:diane)) } },
      -> { visit_locked(visit) { |record| ActiveStorage::Attachment.find(photos.first.id).destroy!; ModerationAction.record!("remove_photo", record, admin: users(:diane)) } },
      -> { Visit.find(visit.id).destroy! }
    )
    assert_gone
    assert_empty ActiveStorage::Attachment.where(id: photos)
  end

  test "un admin qui tient déjà la visite finit d'en retirer la photo, la suppression attend" do
    visit, photo = visits(:petit_cafe_alice), add_photo_record(visits(:petit_cafe_alice))
    locked = Queue.new
    results = at_once(
      -> { visit_locked(visit) { locked << true; sleep 0.5; ActiveStorage::Attachment.find(photo.id).destroy! } },
      -> { locked.pop; User.find(@alice.id).delete_account! }
    )
    assert results.none?(Exception), results.inspect
    assert_gone
  end

  test "plusieurs visites du même restaurant, verrouillées ailleurs de la plus récente à la plus ancienne" do
    visits = [ 3, 2, 1 ].map { |days| Visit.create!(user: @alice, restaurant: restaurants(:nouveau), created_at: days.days.ago, **rated) }
    # Même date : l'identifiant départage.
    visits << Visit.create!(user: @alice, restaurant: restaurants(:nouveau), created_at: visits.last.created_at, visited_on: 30.days.ago, **rated)
    locked = Queue.new
    lock_newest_first = -> {
      Visit.transaction do
        visits.reverse.each { |visit| Visit.lock.find_by(id: visit.id).then { locked << true; sleep 0.3 } }
      end
    }
    results = at_once(lock_newest_first, -> { locked.pop; User.find(@alice.id).delete_account! })
    assert results.none?(Exception), results.inspect
    assert_gone
  end

  test "pendant la validation d'une visite qui en remplace de plus anciennes, avant ou après" do
    oldest, older, latest = [ 3, 2, 1 ].map { |days| Visit.create!(user: @alice, restaurant: restaurants(:nouveau), created_at: days.days.ago, **rated) }
    locked = Queue.new
    results = at_once(
      -> { visit_locked(latest) { |visit| locked << true; sleep 0.5; visit.approve! } },
      -> { locked.pop; User.find(@alice.id).delete_account(FIXTURE_PASSWORD) }
    )
    assert results.none?(Exception), results.inspect
    assert_gone

    bob = users(:bob)
    visits = [ 3, 2, 1 ].map { |days| Visit.create!(user: bob, restaurant: restaurants(:nouveau), created_at: days.days.ago, **rated) }
    results = at_once(-> { slowly(User.find(bob.id)).delete_account(FIXTURE_PASSWORD) }, *visits.map { |visit| -> { sleep 0.4; visit_locked(visit, &:approve!) } })
    assert_empty results.grep(Exception).reject { |error| error.is_a?(ActiveRecord::RecordNotFound) }, results.inspect
    assert_not User.exists?(bob.id)
    assert_empty Visit.where(id: [ oldest, older, latest, *visits ])
  end

  test "pendant une réaction, un signalement, un restaurant ajouté avec sa visite, une connexion" do
    require_vips
    photo = add_photo_record(visits(:petit_cafe_bob))
    both_orders(
      -> { Reaction.set(visits(:petit_cafe_bob), User.find(@alice.id), "👍") },
      -> { PhotoReport.report(photo, User.find(@alice.id)) },
      -> { visit_with_new_restaurant(User.find(@alice.id)).submit(new_photos: [ upload ]) },
      -> { UserSession.start(User.find(@alice.id)) }
    )
    assert_gone
  end

  test "deux comptes qui ont réagi l'un à l'autre, supprimés ensemble" do
    5.times { |n| counted_visit(@alice, restaurants(:nouveau), comment: n.to_s, created_at: (n + 2).days.ago).then { |visit| Reaction.set(visit, users(:bob), "👍") } }
    5.times { |n| counted_visit(users(:bob), restaurants(:nouveau), comment: n.to_s, created_at: (n + 2).days.ago).then { |visit| Reaction.set(visit, @alice, "👍") } }
    results = at_once(*[ @alice, users(:bob) ].map { |user| -> { User.find(user.id).delete_account! } })
    assert results.none?(Exception), results.inspect
    assert_empty Reaction.where(user_id: [ @alice.id, users(:bob).id ])
  end

  test "le même compte deux fois : une seule suppression" do
    results = at_once(*Array.new(2) { -> { slowly(User.find(@alice.id)).delete_account! } })
    assert_equal 1, results.grep(ActiveRecord::RecordNotFound).size, results.inspect
    assert_gone
  end

  test "les deux derniers admins partent, ou partent et sont suspendus, ensemble : il en reste un" do
    [ ->(user) { user.delete_account! }, ->(user) { user.suspend! } ].each do |other|
      member("stop", "renfort#{User.maximum(:id)}".last(20)).update!(admin: true)
      admins = User.active.where(admin: true).to_a
      results = at_once(-> { slowly(User.find(admins.first.id)).delete_account! }, -> { other.call(User.find(admins.last.id)) })
      assert_equal 1, results.grep(User::LastAdminError).size, results.inspect
      assert_equal 1, User.active.where(admin: true).count
    end
  end

  private

  # La suppression en même temps que les actions, qui réussissent avant elle ou ne trouvent
  # plus le compte après : jamais d'autre erreur (blocage, clé étrangère).
  def both_orders(*actions)
    results = at_once(*actions, -> { slowly(User.find(@alice.id)).delete_account! })
    unexpected = results.grep(Exception).reject { |error| error.is_a?(ActiveRecord::RecordNotFound) }
    assert_empty unexpected, unexpected.map(&:full_message).join("\n")
  end

  def assert_gone
    assert_not User.exists?(@alice.id)
    [ Visit, Reaction, Restaurant, PhotoReport, UserSession ].each { |model| assert_empty model.where(user_id: @alice.id), model.name }
    assert_empty ActiveStorage::Attachment.where(record_type: "Visit").where.not(record_id: Visit.select(:id))
  end

  def visit_locked(visit)
    record = Visit.find(visit.id)
    record.with_lock { sleep 0.1; yield record }
  end

  # Laisse aux autres le temps d'arriver, tout étant déjà verrouillé.
  def slowly(user)
    user.define_singleton_method(:destroy!) { sleep 0.3; super() }
    user
  end

  def at_once(*actions)
    ready = Queue.new
    threads = actions.map do |action|
      Thread.new do
        ready.pop
        ActiveRecord::Base.connection_pool.with_connection { action.call }
      rescue StandardError => error
        error
      end
    end
    actions.size.times { ready << true }
    threads.map(&:value)
  end
end
