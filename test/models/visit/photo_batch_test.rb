require "test_helper"

class Visit::PhotoBatchTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup { require_vips }

  test "stocke l'image réencodée et ses variantes, jamais le fichier reçu" do
    original = phone_jpeg
    batch = Visit::PhotoBatch.new([ upload(original, "Café chez Alice.jpg", "image/jpeg") ])
    assert_nil batch.store

    blob = batch.blobs.sole
    images = [ blob, *blob.variant_records.map { |record| record.image.blob } ]
    assert_equal 3, images.size
    images.each do |stored|
      bytes = stored.download
      assert_not_equal original, bytes
      assert_no_match(/exif|gps|xmp|iptc|iccp|secret|telephone/i, bytes)
      assert_empty Vips::Image.new_from_buffer(bytes, "").get_fields.grep(/exif|xmp|iptc|icc|orientation|profile/)
      assert_equal "image/webp", stored.content_type
      assert_equal "photo.webp", stored.filename.to_s
    end
    assert_equal [ 30, 60 ], blob.metadata.values_at("width", "height")
  end

  test "les variantes sont prêtes et rien ne reste à analyser" do
    batch = Visit::PhotoBatch.new([ upload(image(3000, 1500).write_to_buffer(".jpg")) ])
    batch.store
    assert_no_enqueued_jobs do
      visits(:petit_cafe_alice).photos.attach(batch.blobs)
    end
    sizes = Visit.photo_variants.transform_values do |variant|
      record = batch.blobs.sole.variant_records.find_by!(variation_digest: batch.blobs.sole.variant(variant.transformations).variation.digest)
      Vips::Image.new_from_buffer(record.image.download, "").size
    end
    assert_equal({ thumb: [ 400, 200 ], medium: [ 1200, 600 ] }, sizes)
  end

  test "si une seule photo est refusée, aucune n'est stockée" do
    assert_no_difference -> { ActiveStorage::Blob.count } do
      batch = Visit::PhotoBatch.new([ upload, upload("du texte") ])
      assert_equal :unsupported_format, batch.store
      assert_empty batch.blobs
    end
  end

  test "stockage en panne : erreur claire, et ce qui a été stocké est rendu" do
    calls = 0
    failing = ->(*, **) { (calls += 1) > 3 ? raise(IOError, "panne") : nil }
    batch = Visit::PhotoBatch.new([ upload, upload ])
    with_method(ActiveStorage::Service::DiskService, :upload, failing) do
      assert_equal :storage_unavailable, batch.store
    end
    batch.discard
    assert_enqueued_jobs batch.blobs.size, only: PurgePhotoJob
  end

  test "stockage non configuré : erreur claire" do
    require "active_storage/service/unconfigured_service"
    service = ActiveStorage::Service::UnconfiguredService.new
    with_method(ActiveStorage::Service::DiskService, :upload, ->(*, **) { service.upload }) do
      assert_equal :storage_unavailable, Visit::PhotoBatch.new([ upload ]).store
    end
  end

  test "discard supprime les fichiers et les lignes" do
    batch = Visit::PhotoBatch.new([ upload ])
    batch.store
    blobs = batch.blobs + batch.blobs.sole.variant_records.map { |record| record.image.blob }
    assert blobs.all? { |blob| stored?(blob) }

    perform_enqueued_jobs { batch.discard }
    assert blobs.none? { |blob| stored?(blob) }
    assert_empty ActiveStorage::Blob.where(id: blobs.map(&:id))
  end
end
