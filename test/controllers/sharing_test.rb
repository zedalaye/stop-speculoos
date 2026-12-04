require "test_helper"

# Partager sur les réseaux : aperçus (Open Graph, Twitter), images, liens simples, pages
# d'équipe publiques, équipe proposée à l'inscription. Aucun script ni image d'un réseau.
class SharingTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ActionMailer::TestHelper

  TEAM_NAMES = { "stop" => "Stop Speculoos", "love" => "Love Speculoos" }.freeze
  IMAGES = { "generic" => "apercu-generique-1.png", "stop" => "apercu-stop-1.png", "love" => "apercu-love-1.png" }.freeze
  PAGES = { "/" => "generic", "/regles" => "generic", "/equipes/stop" => "stop", "/equipes/love" => "love" }.freeze
  EN = { "Accept-Language" => "en" }.freeze

  def meta(attribute, name)
    css_select("meta[#{attribute}='#{name}']").map { |tag| tag["content"] }
  end

  def with_app_host(host)
    previous = ENV["APP_HOST"]
    ENV["APP_HOST"] = host
    yield
  ensure
    ENV["APP_HOST"] = previous
  end

  def three_people(team, place: restaurants(:nouveau))
    3.times { |n| counted_visit(member(team, "#{team}#{n}"), place, accompaniment: "speculoos", enthusiasm: 3, welcome: 3, ending: 3) }
  end

  # --- aperçus ---

  test "balises Open Graph et Twitter de chaque page, en français" do
    PAGES.each do |path, image|
      get path
      assert_response :success, path
      title = css_select("title").text
      assert_equal [ title ], meta(:property, "og:title"), path
      assert_equal [ title ], meta(:name, "twitter:title"), path
      description = meta(:name, "description").first
      assert description.present?, path
      assert_equal [ description ], meta(:property, "og:description"), path
      assert_equal [ description ], meta(:name, "twitter:description"), path
      assert_equal [ "http://www.example.com/partage/#{IMAGES.fetch(image)}" ], meta(:property, "og:image"), path
      assert_equal meta(:property, "og:image"), meta(:name, "twitter:image"), path
      assert_equal [ "summary_large_image" ], meta(:name, "twitter:card"), path
      assert_equal %w[1200], meta(:property, "og:image:width"), path
      assert_equal %w[630], meta(:property, "og:image:height"), path
      assert_equal [ "fr_FR" ], meta(:property, "og:locale"), path
      assert_equal [ "website" ], meta(:property, "og:type"), path
      assert_equal [ "http://www.example.com#{path == "/" ? "" : path}" ], meta(:property, "og:url"), path
      assert meta(:property, "og:image:alt").first.present?, path
      assert_equal meta(:property, "og:image:alt"), meta(:name, "twitter:image:alt"), path
    end
  end

  test "balises de chaque page, en anglais" do
    PAGES.each do |path, image|
      get path, headers: EN
      assert_equal [ "en_US" ], meta(:property, "og:locale"), path
      assert_equal [ "http://www.example.com/partage/#{IMAGES.fetch(image)}" ], meta(:property, "og:image"), path
      assert_no_match(/translation[ _]missing/i, response.body, path)
    end

    get "/equipes/love", headers: EN
    assert_equal [ "Team Love Speculoos" ], meta(:property, "og:title")
    assert_match(/hands off my speculoos/, meta(:property, "og:description").first)
    get "/equipes/stop"
    assert_equal [ "Équipe Stop Speculoos" ], meta(:property, "og:title")
    assert_match(/surprenez-moi/, meta(:property, "og:description").first)
  end

  test "les adresses sont absolues, avec APP_HOST, et sans paramètre ni requête" do
    with_app_host("k-fe.fr") do
      get "/equipes/love?utm_source=x&fbclid=y"
      assert_equal [ "https://k-fe.fr/partage/apercu-love-1.png" ], meta(:property, "og:image")
      assert_equal [ "https://k-fe.fr/equipes/love" ], meta(:property, "og:url")
      get "/"
      assert_equal [ "https://k-fe.fr" ], meta(:property, "og:url")
      assert_select "#share-site-box[data-share-url-value=?]", "https://k-fe.fr"
    end
  end

  test "les trois images sont servies, en 1200 × 630" do
    IMAGES.each_value do |file|
      get "/partage/#{file}"
      assert_response :success
      assert_equal "image/png", response.media_type
      assert_equal [ 1200, 630 ], response.body.byteslice(16, 8).unpack("NN"), file
      assert_operator response.body.bytesize, :<, 300_000, file
      assert_equal File.binread(Rails.root.join("public/partage", file)), response.body
    end
    assert_equal IMAGES, ShareHelper::IMAGES
  end

  # --- pages d'équipe ---

  test "page d'équipe sans compte : slogan, mascotte, bouton vers l'inscription avec l'équipe" do
    TEAM_NAMES.each do |team, name|
      get "/equipes/#{team}"
      assert_response :success
      assert_equal "/equipes/#{team}", team_page_path(team)
      assert_select "body.kermesse h1", name
      assert_select "#team-slogan", I18n.t("teams.slogans.#{team}")
      assert_select "#team-page svg[aria-hidden=true]"
      assert_select "#team-join a.btn[href=?]", sign_up_path(team: team), "Rejoindre l'équipe"
      assert_select "a[href=?]", team_page_path((Scoring::TEAMS - [ team ]).first)
    end
    get "/equipes/chocolat"
    assert_response :not_found
  end

  test "la note de l'équipe n'apparaît qu'avec 3 personnes, sans pseudo" do
    get "/equipes/love"
    assert_select "#team-score .score-missing", "Encore 3 personnes"
    assert_select "#team-score .score-value", 0

    2.times { |n| counted_visit(member("love", "pseudoamoi#{n}"), restaurants(:nouveau), accompaniment: "speculoos", enthusiasm: 3, welcome: 3, ending: 3) }
    get "/equipes/love"
    assert_select "#team-score .score-missing", "Encore 1 personne"

    three_people("love", place: restaurants(:bistrot))
    get "/equipes/love"
    assert_select "#team-score .score-value", "10,0"
    assert_select "#team-score .review-count", "5 avis"
    assert_no_match(/pseudoamoi|love0|love1|alice|bob/i, response.body.sub(/<nav.*?<\/nav>/m, ""))
    get "/equipes/stop"
    assert_select "#team-score .score-missing", "Encore 3 personnes"
  end

  test "connecté, la page mène à Mon compte au lieu de l'inscription" do
    sign_in_as users(:alice)
    get "/equipes/love"
    assert_select "#team-join a[href=?]", account_path(anchor: "team")
    assert_select "#team-join a[href=?]", sign_up_path(team: "love"), 0
    get "/equipes/stop"
    assert_select "#team-join", /Tu es dans cette équipe/
  end

  # --- équipe proposée à l'activation ---

  test "l'équipe proposée est cochée à l'activation, sans rien enregistrer avant" do
    assert_no_difference -> { User.count } do
      get sign_up_path(team: "love")
    end
    assert_response :success
    carole = users(:carole)
    assert_nil carole.reload.team

    get activate_path
    assert_select "input[type=radio][name='user[team]'][value=love][checked]"
    assert_select "input[type=radio][name='user[team]'][checked]", 1

    # Modifiable : l'équipe choisie dans le formulaire est celle qui compte.
    patch activate_path, params: { token: carole.generate_token_for(:activation), user: { username: "carole", password: "nouveau-mdp", password_confirmation: "nouveau-mdp", team: "stop" } }
    assert_redirected_to root_path
    assert_equal "stop", carole.reload.team
    get activate_path
    assert_select "input[type=radio][checked]", 0
  end

  test "valeur invalide ignorée, ni cochée ni retenue" do
    [ "chocolat", "", "STOP", [ "love" ], { "a" => "love" } ].each do |value|
      get sign_up_path, params: { team: value }
      assert_response :success
      get activate_path
      assert_select "input[type=radio][name='user[team]'][checked]", 0
    end

    get sign_up_path(team: "love")
    get sign_up_path(team: "chocolat")
    get activate_path
    assert_select "input[type=radio][value=love][checked]", 1 # la proposition valide reste
  end

  test "sans proposition, aucune équipe n'est cochée, et l'adresse d'activation n'en porte pas" do
    get activate_path, params: { team: "love" }
    assert_select "input[type=radio][checked]", 0

    get sign_up_path(team: "love")
    perform_enqueued_jobs { post sign_up_path, params: { user: { email: "dora@example.com", age_confirmed: "1" } } }
    link = ActionMailer::Base.deliveries.last.to_s[%r{https?://\S*/activate\S*}]
    assert link.present?
    assert_no_match(/team|equipe|love/, link)
    assert_nil User.find_by!(email: "dora@example.com").team
    get activate_path
    assert_select "input[type=radio][value=love][checked]", 1
  end

  # --- liens de partage ---

  test "pied de page : liens simples encodés, pour tous, sur toutes les pages" do
    text = "Pour ou contre le speculoos avec le café ? Viens jouer sur Un p’tit café ?"
    url = "http://www.example.com"
    expected = {
      "Facebook" => "https://www.facebook.com/sharer/sharer.php?u=#{ERB::Util.url_encode(url)}",
      "X" => "https://x.com/intent/post?text=#{ERB::Util.url_encode(text)}&url=#{ERB::Util.url_encode(url)}",
      "WhatsApp" => "https://wa.me/?text=#{ERB::Util.url_encode("#{text} #{url}")}",
      "Bluesky" => "https://bsky.app/intent/compose?text=#{ERB::Util.url_encode("#{text} #{url}")}",
      "LinkedIn" => "https://www.linkedin.com/sharing/share-offsite/?url=#{ERB::Util.url_encode(url)}",
      "E-mail" => "mailto:?subject=#{ERB::Util.url_encode("Un p’tit café ?")}&body=#{ERB::Util.url_encode("#{text}\n\n#{url}")}"
    }
    [ "/", "/regles", "/equipes/stop", "/donnees-personnelles" ].each do |path|
      get path
      assert_select "footer details#share-site summary", "Partager Un p’tit café ?"
      links = css_select("footer #share-site-box .share-links a").to_h { |a| [ a.text.strip.sub(/ \(s'ouvre.*/, ""), a["href"] ] }
      assert_equal expected, links, path
    end
    assert_includes expected["X"], "%20", "espaces en %20"
    assert_no_match(/[?&]text=[^&]*\+/, expected["X"])
    expected.each_value { |href| assert_no_match(/utm_|fbclid|ref=|source=|tracking/i, href) }

    get "/"
    css_select("footer .share-links a[href^=https]").each do |a|
      assert_equal "_blank", a["target"]
      assert_equal "noopener noreferrer", a["rel"]
    end
    get "/", headers: EN
    assert_select "footer summary", "Share Un p’tit café ?"
    assert_select "footer .share-links a[href^=mailto]", "Email"
    assert_select "footer #share-site-box[data-share-text-value=?]", "For or against speculoos with your coffee? Come and play on Un p’tit café ?"
  end

  test "sans JavaScript : liens et lien à copier à la main ; boutons du script cachés" do
    get "/"
    assert_select "#share-site-box .share-links a", 6
    assert_select "#share-site-box input[readonly][value=?]", "http://www.example.com"
    assert_select "#share-site-box [data-share-target=native][hidden]", 1
    assert_select "#share-site-box button[data-share-target=copy][hidden]", 1
    assert_select "#share-site-box [role=status]"
  end

  test "Mon compte : message de l'équipe et lien vers sa page, seulement avec une équipe" do
    sign_in_as users(:bob)
    get account_path
    assert_select "#share-team-text", "Je suis Love Speculoos : touche pas à mon speculoos ! Et toi, tu es dans quelle équipe ?"
    assert_select "#share-team-box[data-share-url-value=?]", "http://www.example.com/equipes/love"
    link = css_select("#share-team-box .share-links a").to_h { |a| [ a.text.strip.sub(/ \(s'ouvre.*/, ""), a["href"] ] }
    assert_equal "https://wa.me/?text=" + ERB::Util.url_encode("Je suis Love Speculoos : touche pas à mon speculoos ! Et toi, tu es dans quelle équipe ? http://www.example.com/equipes/love"), link["WhatsApp"]

    delete sign_out_path
    sign_in_as users(:alice)
    get account_path
    assert_select "#share-team-text", /Je suis Stop Speculoos : surprenez-moi ! Et toi/
    assert_select "#share-team-box[data-share-url-value=?]", "http://www.example.com/equipes/stop"

    get account_path, headers: EN
    assert_select "#share-team-text", "I'm Stop Speculoos: surprise me! What about you, which team are you on?"
  end

  test "Mon compte sans équipe : rien à partager" do
    user = User.create!(email: "ancien@example.com", username: "ancien", password: FIXTURE_PASSWORD, activated_at: Time.current)
    sign_in_as user
    get account_path
    assert_select "#share-team", 0
    assert_select "#share-site", 1
  end

  # --- aucun réseau social chargé ---

  test "aucun script, iframe, image ni feuille de style d'un réseau social, CSP inchangée" do
    [ "/", "/regles", "/equipes/stop", "/equipes/love", "/donnees-personnelles", sign_up_path ].each do |path|
      get path
      sources = css_select("script[src], iframe, img[src], link[href], source, embed, object, form").flat_map { |node| node.attributes.slice("src", "href", "action").values.map(&:value) }
      sources.each { |source| assert_no_match %r{\Ahttps?://|\A//}, source, "#{path} : #{source}" unless source.start_with?("http://www.example.com") }
      assert_equal 0, css_select("iframe").size
      assert_no_match(/facebook\.net|connect\.facebook|platform\.twitter|twimg|licdn|addtoany|sharethis|addthis/i, response.body)
      assert_equal "default-src 'self'", response.headers["Content-Security-Policy"].split("; ").first
      assert_equal [ "'self'" ], css_select("meta[name=csp-nonce]").any? ? response.headers["Content-Security-Policy"][/script-src ([^;]*)/, 1].split.grep_v(/nonce/) : [ "'self'" ]
      assert_no_match(/https:\/\/(www\.)?(facebook|x|twitter|bsky|linkedin|wa)\./, response.headers["Content-Security-Policy"])
    end
  end

  test "page Données personnelles : toujours aucun traceur, et le partage y est expliqué" do
    get "/donnees-personnelles"
    assert_select "#summary p", /sans publicité ni traceur/
    assert_select "#cookie p", /aucun traceur/
    assert_select "#cookie p", /l'équipe proposée/
    assert_select "#share", /rien n'est chargé chez Facebook, X, WhatsApp, Bluesky ou LinkedIn avant ton clic/
    get "/donnees-personnelles", headers: EN
    assert_select "#share", /nothing is loaded from Facebook, X, WhatsApp, Bluesky or LinkedIn before you click/
  end
end
