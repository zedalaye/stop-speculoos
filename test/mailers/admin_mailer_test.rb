require "test_helper"

class AdminMailerTest < ActionMailer::TestCase
  test "photos signalées : un nombre et un lien, dans les deux langues" do
    { fr: [ "1 photo signalée", "3 photos signalées" ], en: [ "1 reported photo", "3 reported photos" ] }.each do |locale, subjects|
      [ 1, 3 ].zip(subjects).each do |count, subject|
        mail = I18n.with_locale(locale) { AdminMailer.photo_reports(users(:diane), count).message }
        assert_equal [ "diane@example.com" ], mail.to
        assert_equal "Un p’tit café\u00a0? #{subject}", mail.subject
        [ mail.text_part, mail.html_part ].each do |part|
          assert_match "http://example.com/admin/photos", part.decoded
          assert_match(/#{count} photo/, part.decoded)
          assert_no_match(/translation[ _]missing|&amp;(#|nbsp|rsquo)/i, part.decoded)
        end
      end
    end
  end
end
