require "test_helper"

class ContentSecurityPolicyTest < ActionDispatch::IntegrationTest
  SCRIPT_SHA256 = "39ee93464f11fe3847137e50c0dc8189f706c460e36989ea7871bf7d540f3306".freeze
  STYLE_SHA256 = "a7837102824184820dfa198d1ebcd109ff6d0ff9a2672a074b9a1b4d147d04c6".freeze

  test "aucun script ni style en ligne sans nonce, sources limitées" do
    get root_path
    script, style, img = %w[script-src style-src img-src].map { |name| directive(name) }

    [ script, style ].each do |sources|
      assert_empty sources & %w['unsafe-inline' 'unsafe-eval' * https: data:]
    end
    assert_equal [ "'self'" ], script.grep_v(/\A'nonce-/)
    assert_equal [ "'self'" ], style.grep_v(/\A'nonce-/)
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

  test "scripts et feuilles de style sont tous servis par l'application" do
    get root_path
    sources = css_select("script[src]").pluck("src") + css_select("link[rel=stylesheet], link[rel=modulepreload]").pluck("href")
    sources += JSON.parse(css_select("script[type=importmap]").text).fetch("imports").values
    assert sources.any? { |source| source.include?("leaflet") }
    sources.each { |source| assert source.start_with?("/assets/"), source }

    css_select("link[rel=stylesheet]").pluck("href").grep(/leaflet/).each do |href|
      get href
      assert_response :success
      assert_match %r{url\("?/assets/images/layers-}, response.body
    end
  end

  test "Leaflet est la version 1.9.4 publiée sur npm" do
    # Le JavaScript ne diffère du paquet que par le renvoi à la carte de sources, retiré.
    script = Rails.root.join("vendor/javascript/leaflet.js").binread + "//# sourceMappingURL=leaflet-src.esm.js.map\n"
    assert_equal SCRIPT_SHA256, Digest::SHA256.hexdigest(script)
    assert_equal STYLE_SHA256, Digest::SHA256.file(Rails.root.join("vendor/assets/leaflet/leaflet.css")).hexdigest
    assert_path_exists Rails.root.join("vendor/assets/leaflet/LICENSE")
  end

  test "ni style en attribut ni gestionnaire d'événement en ligne" do
    files = Rails.root.glob("app/{views,javascript}/**/*.{erb,js}").reject { |path| path.to_s.match?(%r{/(admin_mailer|user_mailer|layouts/mailer)}) }
    assert files.any?
    files.each { |path| assert_no_match(/\s(style|on[a-z]+)="/, path.read, path.to_s) }
  end

  private

  def directive(name)
    policy = response.headers["Content-Security-Policy"].to_s.split(";").map(&:split)
    policy.find { |words| words.first == name }.to_a.drop(1)
  end
end
