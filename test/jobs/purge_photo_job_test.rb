require "test_helper"

class PurgePhotoJobTest < ActiveJob::TestCase
  setup { require_vips }

  test "ne touche pas à une photo rattachée à une visite" do
    blob = add_photos(visits(:petit_cafe_alice)).sole.blob
    PurgePhotoJob.perform_now(blob.id)
    assert ActiveStorage::Blob.exists?(blob.id)
    assert stored?(blob)
  end

  test "stockage en panne : la base garde la photo à supprimer, et le job réessaie" do
    batch = Visit::PhotoBatch.new([ upload ])
    batch.store
    blob = batch.blobs.sole
    with_method(ActiveStorage::Service::DiskService, :delete, ->(*) { raise IOError, "panne" }) do
      assert_enqueued_with(job: PurgePhotoJob, args: [ blob.id ]) { PurgePhotoJob.perform_now(blob.id) }
    end
    assert ActiveStorage::Blob.exists?(blob.id)

    perform_enqueued_jobs
    assert_not ActiveStorage::Blob.exists?(blob.id)
    assert_not stored?(blob)
  end

  test "photo déjà supprimée : rien à faire" do
    assert_nothing_raised { PurgePhotoJob.perform_now(0) }
    assert_no_enqueued_jobs
  end
end
