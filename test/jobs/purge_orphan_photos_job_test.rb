require "test_helper"

class PurgeOrphanPhotosJobTest < ActiveJob::TestCase
  setup { require_vips }

  test "supprime les photos orphelines de plus d'un jour, fichiers compris, et elles seules" do
    attached = add_photos(visits(:petit_cafe_alice)).sole.blob
    orphan = stored_blob
    files = [ orphan, *orphan.variant_records.map { |record| record.image.blob } ]
    travel 2.days
    recent = stored_blob

    purge
    assert files.none? { |blob| stored?(blob) }
    assert_empty ActiveStorage::Blob.where(id: files.map(&:id))
    [ attached, recent ].each { |blob| assert stored?(blob) }
    assert_equal 2, attached.variant_records.count
  end

  test "supprime les photos d'une visite effacée sans callbacks" do
    visit = visits(:petit_cafe_alice)
    blob = add_photos(visit).sole.blob
    visit.delete
    travel 2.days
    purge
    assert_not stored?(blob)
    assert_not ActiveStorage::Blob.exists?(blob.id)
  end

  test "reprend une suppression que le stockage avait refusée" do
    visit = visits(:petit_cafe_alice)
    blob = add_photos(visit).sole.blob
    visit.destroy!
    clear_enqueued_jobs # les essais ont tous échoué
    travel 2.days
    purge
    assert_not stored?(blob)
    assert_not ActiveStorage::Blob.exists?(blob.id)
  end

  test "est planifié chaque jour en production" do
    tasks = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production").values
    assert_equal [ "every day at 5am" ], tasks.select { |task| task["class"] == "PurgeOrphanPhotosJob" }.pluck("schedule")
  end

  private

  def stored_blob
    batch = Visit::PhotoBatch.new([ upload ])
    batch.store
    batch.blobs.sole
  end

  def purge
    perform_enqueued_jobs { PurgeOrphanPhotosJob.perform_later }
  end
end
