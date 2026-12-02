require "test_helper"

class VisitPhotosTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup { require_vips }

  test "un fichier reçu ou un blob étranger n'est jamais rattaché tel quel" do
    foreign = ActiveStorage::Blob.create_and_upload!(io: file_fixture("cafe.png").open, filename: "cafe.png", content_type: "image/png")
    sources = [
      { io: file_fixture("cafe.png").open, filename: "cafe.png", content_type: "image/png" },
      Rack::Test::UploadedFile.new(file_fixture("cafe.png"), "image/png"),
      foreign,
      foreign.signed_id
    ]
    sources.each do |source|
      visit = new_visit
      visit.photos.attach(source)
      assert_photo_error visit, :invalid_image
    end
  ensure
    foreign&.purge
  end

  test "refuse plus de 5 photos, y compris en plusieurs ajouts" do
    batch = Visit::PhotoBatch.new(Array.new(6) { upload })
    assert_nil batch.store
    visit = new_visit
    batch.blobs.each_slice(2) { |blobs| visit.photos.attach(blobs) }
    assert_photo_error visit, :too_many

    visit = new_visit
    visit.photos.attach(batch.blobs.first(5))
    assert visit.save, visit.errors.full_messages.to_sentence
  end

  test "une visite dont les photos n'ont pas changé ne les relit pas" do
    visit = visits(:petit_cafe_alice)
    add_photos(visit)
    without_vips { assert Visit.find(visit.id).update(comment: "Autre chose") }
  end

  test "les messages existent dans les deux langues" do
    I18n.available_locales.each do |locale|
      %i[too_many quota repeated already_used heic too_large too_many_pixels unsupported_format invalid_image unverifiable storage_unavailable].each do |key|
        assert I18n.exists?("activerecord.errors.models.visit.attributes.photos.#{key}", locale), "#{locale} #{key}"
      end
    end
  end

  test "une photo trop lourde est refusée avec sa taille et un conseil, dans les deux langues" do
    heavy = image.write_to_buffer(".png")
    heavy += "\0" * (16.megabytes - heavy.bytesize)
    { fr: "doivent faire 15 Mo au plus chacune : l'une d'elles en fait 16. Choisis-en une plus légère",
      en: "must be 15 MB at most each: one of them is 16. Choose a lighter one" }.each do |locale, expected|
      I18n.with_locale(locale) do
        visit = new_visit
        assert_not visit.submit(new_photos: [ upload(heavy) ])
        assert_includes visit.errors.full_messages.to_sentence, expected
      end
    end
  end

  test "une photo de téléphone de 8 Mo passe" do
    noise = Vips::Image.gaussnoise(2000, 1500, seed: 3).cast(:uchar)
    photo = noise.bandjoin([ noise.rot180, noise ]).copy(interpretation: :srgb)
    bytes = photo.write_to_buffer(".png")
    assert_operator bytes.bytesize, :>, 5.megabytes
    assert new_visit.submit(new_photos: [ upload(bytes) ])
  end

  test "100 photos par compte, toutes visites confondues" do
    with_quota(3) do
      visit = visits(:petit_cafe_alice)
      add_photos(visit, 2)
      add_photos(visits(:petit_cafe_bob), 2)

      assert_no_difference [ "Visit.count", "ActiveStorage::Blob.count" ] do
        refused = new_visit
        assert_not refused.submit(new_photos: [ upload, upload ])
        assert_equal [ "Photos dépassent la limite de 3 par compte : supprimes-en d'anciennes" ], refused.errors.full_messages
      end
      accepted = new_visit
      assert accepted.submit(new_photos: [ upload ])
      assert_not accepted.revise({}, new_photos: [ upload ])

      replaced = accepted.reload.ordered_photos.sole
      assert accepted.revise({}, new_photos: [ upload ], removed_photo_ids: [ replaced.id ])
      assert visit.reload.revise({ comment: "Sans toucher aux photos" })
    end
  end

  test "les limites tiennent compte de photos ajoutées entre-temps" do
    visit = visits(:petit_cafe_alice)
    add_photos(visit, 3)
    stale = Visit.find(visit.id)
    stale.photos_attachments.load
    add_photos(visit, 2)

    perform_enqueued_jobs { assert_not stale.revise({}, new_photos: [ upload, upload ]) }
    assert stale.errors.of_kind?(:photos, :too_many)
    assert_equal 5, visit.reload.photos.count
    assert_empty ActiveStorage::Blob.unattached
  end

  test "si l'enregistrement échoue, les photos stockées sont supprimées" do
    visit = new_visit
    visit.define_singleton_method(:save) { raise ActiveRecord::StatementInvalid, "panne" }
    perform_enqueued_jobs do
      assert_raises(ActiveRecord::StatementInvalid) { visit.submit(new_photos: [ upload ]) }
    end
    assert_empty ActiveStorage::Blob.all
  end

  test "retirer une photo supprime ses fichiers, pas ceux des autres" do
    visit = visits(:petit_cafe_alice)
    removed, kept = add_photos(visit, 2)
    files = files_of(removed)
    perform_enqueued_jobs { assert visit.revise({}, removed_photo_ids: [ removed.id ]) }
    assert files.none? { |blob| stored?(blob) }
    assert files_of(kept).all? { |blob| stored?(blob) }
    assert_empty ActiveStorage::Blob.where(id: files.map(&:id))
  end

  test "supprimer une visite, un compte ou un restaurant supprime les fichiers et les lignes" do
    { visits(:petit_cafe_alice) => :itself, visits(:brasserie_alice) => :user, visits(:bistrot_bob) => :restaurant }.each do |visit, owner|
      files = files_of(add_photos(visit).sole)
      assert_equal 3, files.size
      perform_enqueued_jobs { visit.public_send(owner).destroy! }
      assert files.none? { |blob| stored?(blob) }, owner
      assert_empty ActiveStorage::Blob.where(id: files.map(&:id))
    end
  end

  test "une suppression annulée ne touche pas aux fichiers" do
    visit = visits(:petit_cafe_alice)
    photo = add_photos(visit).sole
    assert_no_enqueued_jobs do
      Visit.transaction(requires_new: true) { visit.destroy!; raise ActiveRecord::Rollback }
    end
    assert stored?(photo.blob)
  end

  private

  def files_of(photo)
    [ photo.blob, *photo.blob.variant_records.map { |record| record.image.blob } ]
  end

  def with_quota(count)
    original = Visit::MAX_PHOTOS_PER_USER
    Visit.send(:remove_const, :MAX_PHOTOS_PER_USER)
    Visit.const_set(:MAX_PHOTOS_PER_USER, count)
    yield
  ensure
    Visit.send(:remove_const, :MAX_PHOTOS_PER_USER)
    Visit.const_set(:MAX_PHOTOS_PER_USER, original)
  end

  def new_visit
    Visit.new(user: users(:alice), restaurant: restaurants(:nouveau), **rated)
  end

  def assert_photo_error(visit, key)
    assert_not visit.valid?
    assert visit.errors.of_kind?(:photos, key), "#{key} attendu, obtenu #{visit.errors.details[:photos]}"
    assert_not visit.save
    assert_not visit.persisted?
  end
end
