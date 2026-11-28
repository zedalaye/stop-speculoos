require "test_helper"
require "open3"

# En-têtes HTTP de la production, en appelant l'application dans un sous-processus.
class ProductionHttpTest < ActiveSupport::TestCase
  parallelize(workers: 1)

  HOST = "exemple.test".freeze

  # Répond à chaque requête [url, en-têtes] sans base de données.
  SCRIPT = <<~'RUBY'.freeze
    results = JSON.parse(ENV.fetch("REQUESTS")).map do |url, headers|
      env = Rack::MockRequest.env_for(url, { "HTTP_HOST" => URI(url).authority }.merge(headers.to_h))
      status, response_headers, body = Rails.application.call(env)
      body.each { |_| }
      body.close if body.respond_to?(:close)
      { status: status, headers: response_headers.to_h.transform_keys(&:downcase) }
    end
    puts results.to_json
  RUBY

  test "HTTPS : HSTS sans sous-domaines et cookies secure, derrière le proxy" do
    page = call_production([ "http://#{HOST}/sign_in" ]).first
    assert_equal 200, page["status"]
    assert_match(/\Amax-age=\d{8}\z/, page["headers"]["strict-transport-security"])

    cookies = Array(page["headers"]["set-cookie"]).flat_map(&:lines)
    assert cookies.any?, "un cookie de session est attendu"
    cookies.each do |cookie|
      assert_match(/;\s*secure/i, cookie)
      assert_match(/;\s*httponly/i, cookie)
      assert_match(/;\s*samesite=lax/i, cookie)
    end
  end

  test "seul APP_HOST est servi, /up répond toujours" do
    statuses = call_production([
      "http://#{HOST}/sign_in",
      "http://autre.test/sign_in",
      "http://#{HOST}.autre.test/sign_in",
      [ "http://#{HOST}/sign_in", { "HTTP_X_FORWARDED_HOST" => "autre.test" } ],
      "http://127.0.0.1:3000/up",
      "http://autre.test/up"
    ]).map { |result| result["status"] }
    assert_equal [ 200, 403, 403, 403, 200, 200 ], statuses
  end

  test "sans APP_HOST, tout est refusé sauf /up" do
    statuses = call_production([ "http://#{HOST}/sign_in", "http://localhost/", "http://#{HOST}/up" ], "APP_HOST" => nil)
      .map { |result| result["status"] }
    assert_equal [ 403, 403, 200 ], statuses
  end

  test "la CSP est appliquée, CSP_REPORT_ONLY=1 la passe en signalement" do
    headers = call_production([ "http://#{HOST}/sign_in" ]).first["headers"]
    assert_includes headers["content-security-policy"], "default-src 'self'"

    headers = call_production([ "http://#{HOST}/sign_in" ], "CSP_REPORT_ONLY" => "1").first["headers"]
    assert_nil headers["content-security-policy"]
    assert_includes headers["content-security-policy-report-only"], "default-src 'self'"
  end

  test "Google n'est autorisé par la CSP que si sa clé est définie" do
    csp = call_production([ "http://#{HOST}/sign_in" ]).first["headers"]["content-security-policy"]
    assert_no_match(/google|gstatic/, csp)

    csp = call_production([ "http://#{HOST}/sign_in" ], "GOOGLE_MAPS_API_KEY" => "cle-factice").first["headers"]["content-security-policy"]
    assert_match %r{script-src [^;]*https://maps\.googleapis\.com}, csp
    assert_no_match(/(script-src|style-src) [^;]*'unsafe-/, csp, "seul style-src-elem est assoupli")
  end

  private

  def call_production(requests, env = {})
    env = {
      "RAILS_ENV" => "production", "SECRET_KEY_BASE_DUMMY" => "1", "APP_HOST" => HOST, "RESEND_API_KEY" => nil,
      "GOOGLE_MAPS_API_KEY" => nil, "CSP_REPORT_ONLY" => nil, "RAILS_LOG_LEVEL" => "fatal",
      "REQUESTS" => requests.map { |request| Array(request) }.to_json
    }.merge(env)
    output, status = Open3.capture2e(env, Rails.root.join("bin/rails").to_s, "runner", SCRIPT, chdir: Rails.root.to_s)
    assert status.success?, "bin/rails runner (production) a échoué :\n#{output}"
    JSON.parse(output.lines.last)
  end
end
