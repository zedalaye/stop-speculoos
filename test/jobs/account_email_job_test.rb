require "test_helper"

class AccountEmailJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper

  EMAIL = "Dora@example.com".freeze

  test "les arguments enregistrés par Solid Queue ne contiennent pas l'adresse" do
    [ SignUpJob, PasswordResetJob ].each do |job_class|
      SolidQueue::Job.enqueue(job_class.new(SealedEmail.seal(EMAIL)))
      stored = SolidQueue::Job.last
      assert_equal job_class.name, stored.class_name
      assert_unreadable stored.attributes.to_json
    end
  end

  test "request n'enfile que l'adresse chiffrée, quel que soit le compte" do
    [ "dora@example.com", "carole@example.com", "alice@example.com" ].each do |email|
      [ SignUpJob, PasswordResetJob ].each do |job_class|
        job = job_class.request(email)
        assert_unreadable job.serialize.to_json, email
        assert_equal email, SealedEmail.open(job.arguments.sole)
        assert_not job_class.log_arguments
      end
    end
  end

  test "deux chiffrements d'une adresse diffèrent, une valeur altérée est refusée" do
    sealed = SealedEmail.seal(EMAIL)
    assert_not_equal sealed, SealedEmail.seal(EMAIL)
    assert_equal EMAIL, SealedEmail.open(sealed)
    assert_raises(ActiveSupport::MessageEncryptor::InvalidMessage) { SealedEmail.open("x#{sealed}") }
  end

  test "un argument illisible est abandonné sans bloquer la file" do
    assert_no_difference -> { User.count } do
      assert_nothing_raised { perform_enqueued_jobs { SignUpJob.perform_later("illisible") } }
    end
  end

  test "le message d'un échec d'envoi ne cite pas l'adresse" do
    failing = ->(*) { raise Net::SMTPFatalError.new(nil, message: "550 <#{EMAIL}> refusé") }
    original = UserMailer.method(:activation)
    UserMailer.define_singleton_method(:activation) { |*| Struct.new(:deliver_now_proc) { def deliver_now = deliver_now_proc.call }.new(failing) }

    error = assert_raises(AccountEmailJob::DeliveryFailed) { SignUpJob.perform_now(SealedEmail.seal(EMAIL)) }
    assert_equal "Net::SMTPFatalError", error.message
    assert_nil error.cause
  ensure
    UserMailer.define_singleton_method(:activation, original)
  end

  private

  def assert_unreadable(text, email = EMAIL)
    decoded = text.scan(%r{[A-Za-z0-9+/=_-]{8,}}).map { |word| word.unpack1("m").to_s.b }.join(" ")
    [ text, decoded ].each do |content|
      assert_no_match(/#{Regexp.escape(email.split("@").first)}|example\.com/i, content.b)
    end
  end
end
