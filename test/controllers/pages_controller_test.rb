require "test_helper"

class PagesControllerTest < ActionDispatch::IntegrationTest
  NBSP = " ".freeze

  test "les règles s'affichent en français par défaut, en kermesse, avec le texte complet" do
    get rules_path
    assert_response :success
    assert_equal "/regles", rules_path
    assert_select "title", "Les règles du match"
    assert_select "body.kermesse article.box"
    assert_select "h1", "Les règles du match"
    assert_equal [ "Le match", "Comment jouer", "Les points", "Qui a l'avantage", "Notre promesse", "Aux restaurants" ],
      css_select("article h2").map(&:text)
    assert_select "#match p", "Il y a ceux qui adorent leur speculoos avec le café, et ceux qui rêvent d'autre chose. Stop Speculoos veut être surprise. Love Speculoos veut son biscuit. Les deux ont raison, et aucune ne gagne contre un restaurant."
    assert_equal [
      "Choisis ton équipe. Tu peux en changer tous les 30 jours.",
      "Ajoute ta visite et cherche le restaurant dans l'app, par son nom ou avec «#{NBSP}Je suis au restaurant#{NBSP}» : ta position sert sur le moment et n'est jamais gardée. " \
        "S'il n'y est pas, «#{NBSP}Chercher une adresse#{NBSP}» ou «#{NBSP}Chercher autour de moi chez Google#{NBSP}» le trouve chez Google, contacté seulement après ce clic.",
      "Après le repas, prends en photo ta tasse et ce qui l'accompagne. Sans photo, pas de note.",
      "Réponds aux questions.",
      "L'équipe de modération valide ta visite. Elle entre alors dans la galerie de l'accueil, avec ta photo, le restaurant et ton équipe, sans ton pseudo."
    ], css_select("#play ol li").map(&:text)
    assert_select "#points p", "Chaque visite reçoit une note sur 10, selon ton équipe."
    assert_select "#weights", "Ce qui accompagne ta boisson compte pour 60#{NBSP}%, le soin pour 40#{NBSP}%."
    assert_select "#care p", "Les 5 questions, notées de «#{NBSP}Pas vraiment#{NBSP}» à «#{NBSP}Énormément#{NBSP}»#{NBSP}:"
    assert_select "#care p", "«#{NBSP}Je ne sais pas#{NBSP}» ne compte pas. Il faut au moins 3 réponses."
    assert_select "#care li", 5
    assert_select "#example p", "Un speculoos et un service parfait#{NBSP}: 10 chez Love Speculoos, 4 chez Stop Speculoos."
    assert_equal [
      "Chaque équipe a sa note, la moyenne de ses avis.",
      "Il faut les avis de 3 personnes par équipe. Moins de 0,5 d'écart, c'est match nul.",
      "Dans un restaurant, seule ta dernière visite compte. Une ancienne visite remplacée ne compte plus.",
      "Le grand match fait la moyenne de tous les avis qui comptent, tous restaurants réunis. Là aussi, il faut 3 personnes différentes par équipe."
    ], css_select("#advantage p").map(&:text)
    assert_select "#promise p", "On met en avant ce qui est bien fait. On ne retire d'étoile à personne, on ne note pas sans photo et on ne vise personne."
    assert_select "#restaurants p", "Une madeleine maison, un speculoos choisi, un café servi avec le sourire#{NBSP}: tout peut faire gagner un match."
    assert_select "#no-hot-drink h2", "Et si tu ne prends pas de boisson chaude#{NBSP}?"
    assert_select "#no-hot-drink p", "Ce match n'est pas le tien, et on t'aime quand même."
    assert_select "main a.btn[href=?]", sign_up_path
  end

  test "le barème est un tableau avec en-têtes de ligne et de colonne" do
    get rules_path
    assert_equal [ "Avec ta boisson", "Stop Speculoos", "Love Speculoos" ], css_select("table.points-table thead th[scope=col]").map { |cell| cell.text.strip }
    assert_select "table.points-table caption", "Les points de ce qui accompagne ta boisson, sur 10"
    assert_select "table.points-table th[scope=rowgroup][colspan='3']", "Autre chose, selon «#{NBSP}C'était bon et soigné ?#{NBSP}»"
    assert_equal [
      [ "Un speculoos", "0", "10" ], [ "Rien", "5", "0" ],
      [ "Pas vraiment", "4", "1" ], [ "Un peu", "6", "3" ], [ "Beaucoup", "8", "5" ], [ "Énormément", "10", "7" ]
    ], table_rows
    assert_select "table.points-table tbody tr[data-row] > th[scope=row]", 6
  end

  test "les chiffres affichés sont lus dans Scoring et User" do
    biscuit = {
      "love" => { "speculoos" => 9, "nothing" => 2, "other" => [ 11, 12, 13, 14 ] },
      "stop" => { "speculoos" => 1, "nothing" => 6, "other" => [ 15, 16, 17, 18 ] }
    }
    with_constants(Scoring, BISCUIT: biscuit, BISCUIT_WEIGHT: 3/4r, MIN_ANSWERS: 4, MIN_PEOPLE: 7, DRAW_GAP: 3/2r, SCALE: 20) do
      with_constants(User, TEAM_CHANGE_DELAY: 45.days) do
        get rules_path
      end
    end

    assert_select "#play li", "Choisis ton équipe. Tu peux en changer tous les 45 jours."
    assert_select "#points p", "Chaque visite reçoit une note sur 20, selon ton équipe."
    assert_select "#weights", "Ce qui accompagne ta boisson compte pour 75#{NBSP}%, le soin pour 25#{NBSP}%."
    assert_equal [
      [ "Un speculoos", "1", "9" ], [ "Rien", "6", "2" ],
      [ "Pas vraiment", "15", "11" ], [ "Un peu", "16", "12" ], [ "Beaucoup", "17", "13" ], [ "Énormément", "18", "14" ]
    ], table_rows
    assert_select "#care p", /au moins 4 réponses/
    # 3/4 du biscuit et 1/4 d'un soin parfait sur 20.
    assert_select "#example p", /: 11,8 chez Love Speculoos, 5,8 chez Stop Speculoos\./
    assert_select "#advantage p", "Il faut les avis de 7 personnes par équipe. Moins de 1,5 d'écart, c'est match nul."
    assert_select "#advantage p", /il faut 7 personnes différentes par équipe/
  end

  test "aucun chiffre n'est recopié dans les traductions des règles et de la légende" do
    %i[fr en].each do |locale|
      texts = YAML.load_file(Rails.root.join("config/locales/#{locale}.yml")).fetch(locale.to_s)
      checked = strings(texts.fetch("rules")) + strings(texts.fetch("teams").fetch("change_notice").slice("other")) +
        texts.fetch("match").values_at("legend", "points_link")
      assert_operator checked.size, :>, 25
      assert_empty checked.grep(/\d|\b(?:trois|cinq|sept|dix|trente|soixante|quarante|moitié|three|five|ten|thirty|sixty|forty|half)\b/i), locale
    end
  end

  test "les règles s'affichent en anglais selon Accept-Language" do
    get rules_path, headers: { "Accept-Language" => "en-US,en;q=0.9" }
    assert_response :success
    assert_select "h1", "The match rules"
    assert_select "nav a[href=?]", rules_path, "Rules"
    assert_select "#weights", "What comes with your drink counts for 60%, the care for 40%."
    assert_select "#example p", "A speculoos and perfect service: 10 for Love Speculoos, 4 for Stop Speculoos."
    assert_select "#advantage p", "It takes reviews from 3 people per team. A gap under 0.5 is a draw."
    assert_select "#advantage p", "In a restaurant, only your latest visit counts. An older visit that was replaced no longer counts."
    assert_select "#advantage p", /it takes 3 different people per team/
    assert_select "#promise h2", "Our promise"
    assert_select "#no-hot-drink h2", "What if you don't have a hot drink?"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "une langue non prise en charge retombe sur le français" do
    get rules_path, headers: { "Accept-Language" => "de-DE,de;q=0.9" }
    assert_response :success
    assert_select "h1", "Les règles du match"
  end

  test "l'ancienne adresse du manifeste redirige définitivement vers les règles" do
    get "/manifesto"
    assert_response :moved_permanently
    assert_redirected_to "/regles"
  end

  test "le lien « Règles » de la navigation n'est pas masqué sur petit écran" do
    get rules_path
    assert_select "nav a[aria-current=page][href=?]", rules_path, "Règles"
    link = css_select("nav a[href='#{rules_path}']").first
    assert_empty link.ancestors.flat_map { |node| node["class"].to_s.split }.grep("hidden")
  end

  test "connecté, les règles renvoient à l'accueil" do
    sign_in_as users(:alice)
    get rules_path
    assert_select "main a.btn[href=?]", root_path
    assert_select "main a[href=?]", sign_up_path, count: 0
  end

  private

  def table_rows
    css_select("table.points-table tr[data-row]").map { |row| row.css("th, td").map { |cell| cell.text.strip } }
  end

  def strings(tree)
    tree.is_a?(Hash) ? tree.values.flat_map { |value| strings(value) } : [ tree.to_s ]
  end

  # Change des constantes le temps du bloc. Les tests parallèles sont des processus.
  def with_constants(owner, values)
    previous = values.keys.index_with { |name| owner.const_get(name) }
    silence_warnings { values.each { |name, value| owner.const_set(name, value) } }
    yield
  ensure
    silence_warnings { previous&.each { |name, value| owner.const_set(name, value) } }
  end
end
