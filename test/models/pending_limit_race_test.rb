require "test_helper"

# De vrais envois simultanés, chacun avec sa connexion : sans transaction autour du test.
class PendingLimitRaceTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  self.use_transactional_tests = false

  setup { @alice = users(:alice) }

  # Les fixtures sont rechargées avant le test suivant ; pas les photos.
  teardown do
    ActiveStorage::Attachment.where(record_type: "Visit").delete_all
    perform_enqueued_jobs { ActiveStorage::Blob.unattached.ids.each { |id| PurgePhotoJob.perform_later(id) } }
    assert_empty ActiveStorage::Blob.all
  end

  test "restaurants avec leur visite, visites modifiées : le plafond tient si tout arrive ensemble" do
    require_vips
    visits = @alice.visits.moderated.first(2).each { |visit| add_photo_record(visit) }
    missing = Moderatable::MAX_PENDING - 2 - @alice.pending_submissions_count
    missing.times { |n| Visit.create!(user: @alice, restaurant: restaurants(:nouveau), created_at: (n + 2).days.ago, **rated) }

    # Deux places libres : un restaurant et sa visite, ou les deux visites modifiées.
    photos = Array.new(2) { upload }
    results = at_once(
      *photos.map { |photo| -> { slowly(visit_with_new_restaurant(User.find(@alice.id), name: "Ensemble")).submit(new_photos: [ photo ]) } },
      *visits.map { |visit| -> { slowly(Visit.find(visit.id)).revise({ comment: "Ensemble" }) } }
    )
    created, revised = results.first(2).count(true), results.last(2).count(true)
    assert_includes [ [ 1, 0 ], [ 0, 2 ] ], [ created, revised ], results.inspect
    assert_equal Moderatable::MAX_PENDING, @alice.pending_submissions_count
    assert_equal created, Restaurant.where(name: "Ensemble").count
  end

  test "la même photo envoyée dans plusieurs visites à la fois : une seule la garde" do
    require_vips
    bytes = different_image
    existing = @alice.visits.moderated.first
    add_photo_record(existing)

    results = at_once(
      *Array.new(2) { -> { slow_to_insert(User.find(@alice.id).visits.new(restaurant: restaurants(:nouveau), **rated)).submit(new_photos: [ upload(bytes) ]) } },
      -> { slow_to_insert(Visit.find(existing.id)).revise({}, new_photos: [ upload(bytes) ]) }
    )
    assert_equal 1, results.count(true), results.inspect
    checksums = ActiveStorage::Attachment.where(record_type: "Visit").joins(:blob).pluck("active_storage_blobs.checksum")
    assert_equal checksums.uniq, checksums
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

  # La même chose entre la vérification des photos et l'enregistrement.
  def slow_to_insert(visit)
    visit.define_singleton_method(:refuse_copies) { |*photos| super(*photos); sleep 0.5 }
    visit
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
