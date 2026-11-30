require "test_helper"

class OldBrowsersTest < ActionDispatch::IntegrationTest
  OLD_BROWSERS = [
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/80.0.3987.149 Safari/537.36",
    "Mozilla/5.0 (iPhone; CPU iPhone OS 12_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/12.0 Mobile/15E148 Safari/604.1",
    "Mozilla/5.0 (Windows NT 10.0; Trident/7.0; rv:11.0) like Gecko"
  ].freeze

  test "les règles et les pages légales s'ouvrent avec un vieux navigateur" do
    OLD_BROWSERS.each do |agent|
      [ rules_path, legal_notice_path, privacy_path ].each do |path|
        get path, headers: { "User-Agent" => agent }
        assert_response :success, [ path, agent ].inspect
        assert_select "main article h1"
      end
    end
  end

  test "les autres pages demandent toujours un navigateur récent" do
    OLD_BROWSERS.each do |agent|
      [ root_path, sign_in_path, sign_up_path ].each do |path|
        get path, headers: { "User-Agent" => agent }
        assert_response :not_acceptable, [ path, agent ].inspect
      end
    end
  end
end
