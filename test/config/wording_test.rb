require "test_helper"

# Textes affichés : le visiteur est tutoyé, et le produit n'a qu'un nom, écrit une fois.
class WordingTest < ActionDispatch::IntegrationTest
  NAME = "Un p’tit café ?".freeze

  # La maison qui parle à ses clients, pas le site au visiteur.
  QUOTED_VOUS = { "visits.questions.welcome.statement" => "On est content de vous servir." }.freeze
  VOUS = /\b(?:vous|votre|vos|vôtres?)\b/i

  # Les verbes en -ez (« Cliquez ») vouvoient sans pronom. Le slogan de l'équipe Stop,
  # qui s'adresse au restaurant, ne change pas, ni les messages de partage qui le citent.
  VOUS_VERB = /\b(?!(?:chez|assez|nez|rez)\b)\p{L}+ez\b/i
  STOP_SLOGAN = {
    "teams.slogans.stop" => "« Surprenez-moi ! »",
    "share.team.stop" => "Je suis %{team}\u00a0: surprenez-moi\u00a0! Et toi, tu es dans quelle équipe\u00a0?",
    "team_pages.description.stop" => "%{team}\u00a0: surprenez-moi\u00a0! Tout, sauf toujours le même biscuit. Rejoins l'équipe sur %{app}"
  }.freeze

  # « Stop aux Speculoos », « Stop Speculoos », « StopSpeculoos », « Stop the Speculoos ».
  # L'équipe Stop et le speculoos, séparément, restent.
  OLD_NAME = /stop(?:[[:space:]_-]|&nbsp;)*(?:(?:aux?|the|les?)(?:[[:space:]_-]|&nbsp;)+)?sp[eé]c?ulo+s/i

  # Une équipe s'appelle « Stop Speculoos » : écrit exactement ainsi dans sa seule clé, que
  # les autres textes reçoivent. Partout ailleurs, c'est toujours l'ancien nom.
  TEAM_NAME_KEY = "teams.names.stop".freeze
  TEAM_NAME = "Stop Speculoos".freeze

  # Tout ce qui peut s'afficher ou partir par e-mail.
  SHOWN_FILES = "{app/{views,mailers,helpers,controllers,models,jobs,javascript},public}/**/*.{rb,erb,js,html,json,svg,txt}".freeze

  test "fr.yml tutoie le visiteur partout : « vous » seulement dans la citation" do
    texts = translations(:fr)
    assert_operator texts.size, :>, 200
    QUOTED_VOUS.each { |key, text| assert_equal text, texts[key] }

    assert_empty texts.except(*QUOTED_VOUS.keys).select { |_, text| text.match?(VOUS) }
  end

  test "fr.yml : aucun verbe au vouvoiement" do
    texts = translations(:fr)
    STOP_SLOGAN.each { |key, text| assert_equal text, texts[key] }

    assert_empty texts.except(*STOP_SLOGAN.keys).select { |_, text| text.match?(VOUS_VERB) }
  end

  test "la détection du vouvoiement" do
    [ "Vous êtes connecté", "votre compte", "Vos visites", "Connectez-vous" ].each { |text| assert_match VOUS, text }
    [ "Cliquez ici", "choisissez-les", "Réessayez plus tard." ].each { |text| assert_match VOUS_VERB, text }
    [ "Tu es connecté", "chez toi", "assez bon", "Choisis ton équipe" ].each do |text|
      assert_no_match VOUS, text
      assert_no_match VOUS_VERB, text
    end
  end

  test "l'ancien nom du produit n'est plus dans les vues, les e-mails ni les traductions" do
    files = Rails.root.glob(SHOWN_FILES)
    assert_includes files, Rails.root.join("app/views/pwa/manifest.json.erb")
    found = files.select { |file| file.read.match?(OLD_NAME) }
    assert_empty found.map { |file| file.relative_path_from(Rails.root).to_s }

    %i[fr en].each do |locale|
      texts = translations(locale)
      assert_equal TEAM_NAME, texts.fetch(TEAM_NAME_KEY), locale
      assert_empty texts.except(TEAM_NAME_KEY).select { |_, text| text.match?(OLD_NAME) }.keys, locale
    end
  end

  test "la détection de l'ancien nom" do
    [ "Stop aux Speculoos", "Stop Speculoos", "StopSpeculoos", "Stop the Speculoos", "stop-speculoos", "Stop aux speculoos" ].each do |text|
      assert_match OLD_NAME, text
    end
    [ "Équipe Stop", "Stop veut être surprise. Love veut son speculoos.", "Touche pas à mon speculoos !" ].each do |text|
      assert_no_match OLD_NAME, text
    end
  end

  test "le nom est écrit dans la seule clé app.name, la même dans les deux langues" do
    %i[fr en].each do |locale|
      assert_equal NAME, I18n.t("app.name", locale: locale)
      assert_equal [ "app.name" ], translations(locale).select { |_, text| text.match?(/p.tit[[:space:]]caf/i) }.keys, locale
    end
    assert_empty Rails.root.glob(SHOWN_FILES).select { |file| file.read.match?(/p.tit[[:space:]]caf/i) }
  end

  test "titre, métadonnées et navigation reprennent le nom" do
    get root_path
    assert_select "title", NAME
    assert_select "meta[name=application-name][content=?]", NAME
    assert_select "nav .title", NAME
    # L'ancien nom n'est ni dans l'en-tête du document ni dans la navigation ; dans la page,
    # il ne reste que le nom de l'équipe, écrit exactement.
    %w[head nav].each { |part| assert_no_match OLD_NAME, css_select(part).to_s }
    assert_no_match OLD_NAME, response.body.gsub(TEAM_NAME, "")

    get sign_in_path, headers: { "Accept-Language" => "en" }
    assert_select "title", NAME
    assert_select "nav .title", NAME
  end

  test "description de la page, pour les moteurs de recherche et le partage" do
    { "fr" => "Il y a ceux qui adorent leur speculoos avec le café, et ceux qui rêvent d'autre chose. Choisis ton équipe.",
      "en" => "Some love their speculoos with their coffee, others dream of something else. Pick your team." }.each do |locale, description|
      get root_path, headers: { "Accept-Language" => locale }
      assert_select "head meta[name=description][content=?]", description
      assert_select "head meta[property='og:description'][content=?]", description
      assert_select "head meta[property='og:title'][content=?]", NAME
      assert_select "head meta[property='og:site_name'][content=?]", NAME
    end
  end

  test "manifeste PWA : le nom et l'accroche, en JSON sans entité HTML" do
    { fr: "Pour ou contre le speculoos avec le café\u00a0?", en: "For or against speculoos with your coffee?" }.each do |locale, tagline|
      json = I18n.with_locale(locale) { ApplicationController.render(template: "pwa/manifest", formats: :json, layout: false) }
      assert_equal [ NAME, tagline ], JSON.parse(json).values_at("name", "description")
    end
  end

  private

  # Clé complète => texte, lu dans le fichier de la langue.
  def translations(locale)
    flatten(YAML.load_file(Rails.root.join("config/locales/#{locale}.yml")).fetch(locale.to_s))
  end

  def flatten(tree, prefix = nil)
    tree.each_with_object({}) do |(key, value), texts|
      path = [ prefix, key ].compact.join(".")
      value.is_a?(Hash) ? texts.merge!(flatten(value, path)) : texts[path] = value.to_s
    end
  end
end
