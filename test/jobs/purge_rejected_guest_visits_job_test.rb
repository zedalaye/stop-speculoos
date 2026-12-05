require "test_helper"

class PurgeRejectedGuestVisitsJobTest < ActiveJob::TestCase
  setup { @restaurant = restaurants(:bistrot) }

  test "supprime les visites sans compte refusées depuis plus de 30 jours, avec leurs photos et signalements" do
    old = guest_visit("love", @restaurant, moderated: false, rejected_at: 31.days.ago)
    photo = old.photos_attachments.sole
    PhotoReport.report(photo, nil)
    Reaction.set(old, users(:alice), Reaction::ALLOWED_EMOJIS.first)
    assert Reaction.where(reactable: old).exists?
    recent = guest_visit("stop", @restaurant, moderated: false, rejected_at: 29.days.ago)
    pending = guest_visit("stop", @restaurant, moderated: false)
    approved = guest_visit("love", @restaurant)
    rejected_with_account = Visit.create!(user: users(:alice), restaurant: restaurants(:brasserie), moderated: false, rejected_at: 1.year.ago, **rated)

    assert_enqueued_with(job: PurgePhotoJob, args: [ photo.blob_id ]) do
      assert_difference -> { Visit.count }, -1 do
        PurgeRejectedGuestVisitsJob.perform_now
      end
    end
    assert_not Visit.exists?(old.id)
    assert_not ActiveStorage::Attachment.exists?(photo.id)
    assert_empty PhotoReport.where(photo_id: photo.id)
    assert_empty Reaction.where(reactable: old)
    [ recent, pending, approved, rejected_with_account ].each { |visit| assert Visit.exists?(visit.id) }

    perform_enqueued_jobs(only: PurgePhotoJob)
    assert_not ActiveStorage::Blob.exists?(photo.blob_id)
  end

  test "une visite validée depuis la sélection est gardée" do
    old = guest_visit("love", @restaurant, moderated: false, rejected_at: 31.days.ago)
    Visit.define_method(:with_lock) { |*, &block| update_columns(moderated: true, rejected_at: nil); super(&block) }
    assert_no_difference(-> { Visit.count }) { PurgeRejectedGuestVisitsJob.perform_now }
    assert old.reload.moderated?
  ensure
    Visit.remove_method(:with_lock)
  end

  test "la purge est planifiée chaque jour en production" do
    schedule = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production")
    path = Rails.root.join("tmp/recurring_guest_#{Process.pid}.yml")
    path.write({ "test" => schedule }.to_yaml)
    tasks = SolidQueue::Configuration.new(recurring_schedule_file: path).send(:recurring_tasks)
    task = tasks.find { |candidate| candidate.class_name == "PurgeRejectedGuestVisitsJob" }
    assert task&.valid?, "tâche récurrente absente ou invalide"
    assert_in_delta 1.day, task.next_time - Time.current, 1.day
  ensure
    path&.delete if path&.exist?
  end
end
