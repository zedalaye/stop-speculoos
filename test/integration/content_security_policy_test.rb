require "test_helper"

class ContentSecurityPolicyTest < ActionDispatch::IntegrationTest
  test "aucun script ni style en ligne sans nonce, sources limitées" do
    get root_path
    script, style, img = %w[script-src style-src img-src].map { |name| directive(name) }

    [ script, style ].each do |sources|
      assert_empty sources & %w['unsafe-inline' 'unsafe-eval' * https: data:]
    end
    assert_includes script, "https://cdn.jsdelivr.net/npm/leaflet@1.9.4/"
    assert_includes style, "https://unpkg.com/leaflet@1.9.4/"
    assert_includes img, "https://*.tile.openstreetmap.org"
    assert_equal [ "'none'" ], directive("object-src")
    assert_equal [ "'none'" ], directive("base-uri")
    assert_equal [ "'self'" ], directive("form-action")
  end

  test "le nonce change à chaque page et tous les scripts en ligne le portent" do
    nonces = Array.new(2) do
      get root_path
      nonce = directive("script-src").grep(/\A'nonce-/).first[/'nonce-(.+)'/, 1]
      inline = css_select("script:not([src])")
      assert inline.any?
      inline.each { |tag| assert_equal nonce, tag["nonce"] }
      assert_equal nonce, css_select("meta[name=csp-nonce]").first["content"]
      nonce
    end
    assert_equal 2, nonces.uniq.size
  end

  test "les adresses de Leaflet sont couvertes par la CSP" do
    importmap = Rails.root.join("config/importmap.rb").read
    layout = Rails.root.join("app/views/layouts/application.html.erb").read
    get root_path
    assert directive("script-src").any? { |source| importmap.include?(%(pin "leaflet", to: "#{source})) }
    assert directive("style-src").any? { |source| layout.include?(%(href="#{source})) }
  end

  test "ni style en attribut ni gestionnaire d'événement en ligne" do
    files = Rails.root.glob("app/{views,javascript}/**/*.{erb,js}").reject { |path| path.to_s.match?(%r{/(user_mailer|layouts/mailer)}) }
    assert files.any?
    files.each { |path| assert_no_match(/\s(style|on[a-z]+)="/, path.read, path.to_s) }
  end

  private

  def directive(name)
    policy = response.headers["Content-Security-Policy"].to_s.split(";").map(&:split)
    policy.find { |words| words.first == name }.to_a.drop(1)
  end
end
