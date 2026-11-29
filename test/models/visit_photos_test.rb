require "test_helper"

class VisitPhotosTest < ActiveSupport::TestCase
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
      %i[too_many too_large too_many_pixels unsupported_format invalid_image unverifiable storage_unavailable].each do |key|
        assert I18n.exists?("activerecord.errors.models.visit.attributes.photos.#{key}", locale), "#{locale} #{key}"
      end
    end
  end

  private

  def new_visit
    Visit.new(user: users(:alice), restaurant: restaurants(:nouveau), has_speculoos: false)
  end

  def assert_photo_error(visit, key)
    assert_not visit.valid?
    assert visit.errors.of_kind?(:photos, key), "#{key} attendu, obtenu #{visit.errors.details[:photos]}"
    assert_not visit.save
    assert_not visit.persisted?
  end
end
