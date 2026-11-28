require "test_helper"

class HealthCheckTest < ActionDispatch::IntegrationTest
  test "/up répond 200 (sonde de Hatchbox)" do
    get rails_health_check_path
    assert_response :success
  end
end
