require "test_helper"
require "fugit"

class PhotoReportsAlertJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper
  include RateLimitHelper

  test "un signalement lance l'alerte, un second sur la même photo non" do
    photo = add_photo_record(visits(:petit_cafe_alice))
    assert_enqueued_jobs(1, only: PhotoReportsAlertJob) { PhotoReport.report(photo, nil) }
    assert_no_enqueued_jobs(only: PhotoReportsAlertJob) { PhotoReport.report(photo, users(:bob)) }
  end

  test "un e-mail par heure au plus, qui regroupe les signalements" do
    with_rate_limit_store do
      freeze_time do
        report_photos(2)
        assert_emails(1) { PhotoReportsAlertJob.perform_now }
        assert_match "2 photos", last_mail.subject

        3.times do
          report_photos(1)
          assert_no_emails { PhotoReportsAlertJob.perform_now }
          travel 15.minutes
        end
        travel 15.minutes + 1.second
        assert_emails(1) { PhotoReportsAlertJob.perform_now }
        assert_match "3 photos", last_mail.subject

        travel 2.hours
        assert_no_emails { PhotoReportsAlertJob.perform_now }
      end
    end
  end

  test "sans signalement, rien n'est envoyé et l'heure n'est pas entamée" do
    with_rate_limit_store do
      assert_no_emails { PhotoReportsAlertJob.perform_now }
      report_photos(1)
      assert_emails(1) { PhotoReportsAlertJob.perform_now }
    end
  end

  test "à tous les admins activés, et à eux seuls" do
    users(:alice).update!(admin: true)
    users(:carole).update_columns(admin: true)
    report_photos(1)
    assert_emails(2) { PhotoReportsAlertJob.perform_now }
    assert_equal [ [ "alice@example.com" ], [ "diane@example.com" ] ], ActionMailer::Base.deliveries.last(2).map(&:to).sort
  end

  test "sans admin, les signalements attendent" do
    users(:diane).update!(admin: false)
    report_photos(1)
    assert_no_emails { PhotoReportsAlertJob.perform_now }
    users(:diane).update!(admin: true)
    assert_emails(1) { PhotoReportsAlertJob.perform_now }
  end

  test "si l'envoi échoue, l'alerte reste à envoyer et l'erreur ne cite pas d'adresse" do
    report_photos(1)
    failure = ->(*) { raise Net::SMTPFatalError, "550 <diane@example.com>" }
    with_method(Mail::Message, :deliver, failure) do
      error = assert_raises(AccountEmailJob::DeliveryFailed) { PhotoReportsAlertJob.perform_now }
      assert_no_match(/diane/, error.message)
      assert_nil error.cause
    end
    assert_emails(1) { PhotoReportsAlertJob.perform_now }
  end

  test "l'alerte est relancée régulièrement en production" do
    task = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production").fetch("photo_reports_alert")
    assert_equal PhotoReportsAlertJob.name, task["class"]
    assert Fugit.parse(task["schedule"])
  end

  private

  def report_photos(count)
    count.times { PhotoReport.report(add_photo_record(visits(:petit_cafe_alice)), nil) }
  end

  def last_mail
    ActionMailer::Base.deliveries.last
  end
end
