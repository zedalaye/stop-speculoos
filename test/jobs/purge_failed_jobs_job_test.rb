require "test_helper"

class PurgeFailedJobsJobTest < ActiveJob::TestCase
  test "efface les jobs en échec depuis plus longtemps que la durée, et eux seuls" do
    old = failed_job(failed: PurgeFailedJobsJob::RETENTION.ago - 1.minute)
    recent = failed_job(failed: PurgeFailedJobsJob::RETENTION.ago + 1.minute)
    # Anciens, mais pas en échec : en attente, reprise de PurgePhotoJob prévue, terminé.
    waiting = aged(queued_job)
    retrying = aged(queued_job("PurgePhotoJob", scheduled_at: 1.hour.from_now))
    finished = aged(queued_job).tap do |job|
      job.ready_execution.destroy!
      job.update_columns(finished_at: 1.year.ago)
    end

    PurgeFailedJobsJob.perform_now

    assert_equal [ recent, waiting, retrying, finished ].map(&:id).sort, SolidQueue::Job.order(:id).ids
    assert_equal [ recent.id ], SolidQueue::FailedExecution.pluck(:job_id)
    assert_not SolidQueue::Job.exists?(old.id)
    assert retrying.reload.scheduled_execution
    assert waiting.reload.ready_execution
  end

  test "la purge est planifiée chaque jour en production" do
    schedule = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production")
    file = Rails.root.join("tmp/recurring_failed_#{Process.pid}.yml")
    file.write({ "test" => schedule }.to_yaml)

    task = SolidQueue::Configuration.new(recurring_schedule_file: file).send(:recurring_tasks)
      .find { |candidate| candidate.class_name == "PurgeFailedJobsJob" }

    assert task&.valid?, "tâche récurrente absente ou invalide"
    assert_in_delta 1.day, task.next_time - Time.current, 1.day
  ensure
    file&.delete
  end

  private

  def queued_job(class_name = "PurgePhotoJob", scheduled_at: Time.current)
    SolidQueue::Job.create!(queue_name: "default", class_name: class_name, arguments: { "arguments" => [ 1 ] }, scheduled_at: scheduled_at)
  end

  def failed_job(failed:)
    job = aged(queued_job)
    job.ready_execution.destroy!
    job.failed_with(RuntimeError.new("panne"))
    job.failed_execution.update_columns(created_at: failed)
    job
  end

  def aged(job)
    job.tap { |record| record.update_columns(created_at: 1.year.ago) }
  end
end
