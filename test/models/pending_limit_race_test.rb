require "test_helper"

# De vrais envois simultanés, chacun avec sa connexion : sans transaction autour du test.
class PendingLimitRaceTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup { @alice = users(:alice) }

  # Les fixtures sont rechargées avant le test suivant ; pas les photos.
  teardown do
    ActiveStorage::Attachment.delete_all
    ActiveStorage::Blob.delete_all
  end

  test "restaurants, visites modifiées : le plafond tient si tout arrive ensemble" do
    visits = @alice.visits.moderated.first(2).each { |visit| add_photo_record(visit) }
    missing = Moderatable::MAX_PENDING - 1 - @alice.pending_submissions_count
    missing.times { Visit.create!(user: @alice, restaurant: restaurants(:nouveau), **rated) }

    results = at_once(
      *Array.new(2) { -> { slowly(User.find(@alice.id).restaurants.new(name: "Ensemble", address: "7 rue des Arts", latitude: 43.6, longitude: 1.4)).submit } },
      *visits.map { |visit| -> { slowly(Visit.find(visit.id)).revise({ comment: "Ensemble" }) } }
    )
    assert_equal 1, results.count(true), results.inspect
    assert_equal Moderatable::MAX_PENDING, @alice.pending_submissions_count
  end

  test "le décompte voit ce qu'une autre requête vient d'envoyer, malgré le cache de requêtes" do
    User.cache do
      assert_difference -> { @alice.pending_submissions_count } do
        at_once(-> { User.find(@alice.id).restaurants.create!(name: "Ailleurs", address: "8 rue des Arts", latitude: 43.6, longitude: 1.4) })
      end
    end
  end

  test "deux admins suspendus ensemble : il en reste un" do
    @alice.update!(admin: true)
    results = at_once(*[ @alice, users(:diane) ].map { |admin| -> { suspend(admin.id) } })
    assert_equal [ true, User::LastAdminError ].to_set, results.to_set
    assert_equal 1, User.active.where(admin: true).count
  end

  private

  def suspend(id)
    admin = User.find(id)
    admin.define_singleton_method(:update_columns) { |attributes| sleep 0.2; super(attributes) }
    admin.suspend!
  rescue User::LastAdminError => error
    error.class
  end

  # Laisse aux autres le temps de compter avant l'enregistrement.
  def slowly(record)
    record.define_singleton_method(:save) { |**options| sleep 0.2; super(**options) }
    record
  end

  def at_once(*actions)
    ready = Queue.new
    threads = actions.map do |action|
      Thread.new do
        ready.pop
        ActiveRecord::Base.connection_pool.with_connection { action.call }
      end
    end
    actions.size.times { ready << true }
    threads.map(&:value)
  end
end
