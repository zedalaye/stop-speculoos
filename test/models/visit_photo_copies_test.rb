require "test_helper"

# Copies exactes d'une photo, d'après l'empreinte de l'image conservée.
class VisitPhotoCopiesTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  ALREADY_USED = "Photos contiennent une image que tu as déjà mise dans une autre de tes visites : choisis-en une autre".freeze
  REPEATED = "Photos contiennent deux fois la même image : n'en garde qu'une".freeze

  setup do
    require_vips
    @bytes = different_image
    @visit = visits(:petit_cafe_alice)
  end

  test "création : copie d'une photo d'une autre de ses visites validée ou en attente refusée" do
    attach(@visit, @bytes)
    { approved: :approve!, pending: -> { @visit.update!(moderated: false, rejected_at: nil) } }.each do |status, change|
      change.is_a?(Symbol) ? @visit.public_send(change) : change.call
      assert_equal status, @visit.reload.status

      visit = new_visit
      assert_nothing_stored { assert_not visit.submit(new_photos: [ different, copy ]), status }
      assert_equal [ ALREADY_USED ], visit.errors.full_messages
      assert_not visit.persisted?
    end
  end

  test "la photo d'une de ses visites refusées se renvoie, dans le bon restaurant par exemple" do
    attach(@visit, @bytes)
    @visit.reject!

    visit = new_visit
    assert visit.submit(new_photos: [ copy ]), visit.errors.full_messages.to_sentence
    assert_equal @visit.ordered_photos.sole.blob.checksum, visit.ordered_photos.sole.blob.checksum
    # Remise en attente par un admin, elle compte à nouveau.
    @visit.restore!
    other = Visit.new(user: users(:alice), restaurant: restaurants(:brasserie), **rated)
    assert_not other.submit(new_photos: [ copy ])
    assert_equal [ ALREADY_USED ], other.errors.full_messages
  end

  test "à la modification aussi, et les photos des visites refusées comptent toujours dans le plafond du compte" do
    attach(@visit, @bytes)
    @visit.reject!
    other = visits(:bistrot_alice)
    attach(other, different_image)
    assert other.revise({}, new_photos: [ copy ])

    with_const(Visit, :MAX_PHOTOS_PER_USER, 3) do
      visit = new_visit
      assert_not visit.submit(new_photos: [ different ])
      assert_match(/limite de 3 par compte/, visit.errors.full_messages.to_sentence)
    end
  end

  test "création : mêmes pixels, métadonnées et nom différents, c'est une copie" do
    plain = image(60, 30)
    tagged = plain.mutate { |i| i.set_type!(GObject::GSTR_TYPE, "exif-ifd0-Model", "Autre") }
    attach(@visit, plain.jpegsave_buffer)
    assert_not_equal plain.jpegsave_buffer, tagged.jpegsave_buffer

    visit = new_visit
    assert_not visit.submit(new_photos: [ upload(tagged.jpegsave_buffer, "autre.jpg", "image/jpeg") ])
    assert_equal [ ALREADY_USED ], visit.errors.full_messages
  end

  test "modification : copie d'une photo d'une autre de ses visites refusée, rien ne change" do
    attach(@visit, @bytes)
    other = visits(:bistrot_alice)
    kept = attach(other, different_image)

    assert_no_changes -> { [ other.reload.attributes, other.ordered_photos ] } do
      assert_nothing_stored { assert_not other.revise({ comment: "Changé" }, new_photos: [ copy ], removed_photo_ids: [ kept.id ]) }
    end
    assert other.revise({}, new_photos: [ different ])
  end

  test "deux copies dans le même envoi : refusées à la création et à la modification" do
    visit = new_visit
    assert_nothing_stored { assert_not visit.submit(new_photos: [ copy, different, copy ]) }
    assert_equal [ REPEATED ], visit.errors.full_messages

    attach(@visit, different_image)
    assert_nothing_stored { assert_not @visit.revise({}, new_photos: [ copy, copy ]) }
    assert_equal [ REPEATED ], @visit.errors.full_messages
  end

  test "modification : une copie d'une photo gardée est refusée, pas d'une photo remplacée" do
    photo = attach(@visit, @bytes)
    assert_nothing_stored { assert_not @visit.revise({}, new_photos: [ copy ]) }
    assert_equal [ REPEATED ], @visit.errors.full_messages

    assert @visit.reload.revise({}, new_photos: [ copy ], removed_photo_ids: [ photo.id ])
    assert_not_equal photo, @visit.reload.ordered_photos.sole
  end

  test "des visites qui partagent déjà une photo restent modifiables, sans nouvelle copie" do
    other = visits(:bistrot_alice)
    [ @visit, other ].each { |visit| attach(visit, @bytes) }
    attach(@visit, @bytes) # et deux fois dans la même

    assert @visit.reload.revise({ comment: "Texte seul" })
    assert @visit.revise({}, new_photos: [ different ])
    assert_equal 3, @visit.reload.photos.count
    assert @visit.revise({}, removed_photo_ids: [ @visit.ordered_photos.first.id ])

    # Retirée puis remise, ce serait une nouvelle copie.
    assert_not other.reload.revise({}, new_photos: [ copy ], removed_photo_ids: [ other.ordered_photos.sole.id ])
    assert_equal [ ALREADY_USED ], other.errors.full_messages
    assert @visit.reload.approve!
  end

  test "une photo retirée ou dont la visite est supprimée peut resservir" do
    photo = attach(@visit, @bytes)
    attach(@visit, different_image)
    assert @visit.reload.revise({}, removed_photo_ids: [ photo.id ])
    visit = new_visit
    assert visit.submit(new_photos: [ copy ]), visit.errors.full_messages.to_sentence

    visit.destroy!
    assert new_visit.submit(new_photos: [ copy ])
  end

  test "la photo d'un autre compte est acceptée" do
    attach(visits(:petit_cafe_bob), @bytes)
    visit = new_visit
    assert visit.submit(new_photos: [ copy ]), visit.errors.full_messages.to_sentence
    assert_empty visit.errors

    attach(@visit, different_image)
    visit.destroy!
    assert @visit.revise({}, new_photos: [ copy ])
  end

  private

  def with_const(owner, name, value)
    previous = owner.const_get(name)
    silence_warnings { owner.const_set(name, value) }
    yield
  ensure
    silence_warnings { owner.const_set(name, previous) }
  end

  def new_visit
    Visit.new(user: users(:alice), restaurant: restaurants(:nouveau), **rated)
  end

  def copy
    upload(@bytes)
  end
  alias_method :different, :upload

  # Photo en place, comme avant ces vérifications.
  def attach(visit, bytes)
    batch = Visit::PhotoBatch.new([ upload(bytes) ])
    assert_nil batch.store
    ActiveStorage::Attachment.insert!({ name: "photos", record_type: "Visit", record_id: visit.id, blob_id: batch.blobs.sole.id })
    visit.reload.ordered_photos.last
  end

  # Ni ligne ni fichier de plus, une fois les suppressions faites.
  def assert_nothing_stored(&block)
    keys = []
    ActiveSupport::Notifications.subscribed(->(event) { keys << event.payload[:key] }, "service_upload.active_storage") do
      assert_no_difference([ "ActiveStorage::Blob.count", "ActiveStorage::Attachment.count" ]) { perform_enqueued_jobs(&block) }
    end
    assert_not_empty keys
    assert_empty keys.select { |key| ActiveStorage::Blob.service.exist?(key) }
  end
end
