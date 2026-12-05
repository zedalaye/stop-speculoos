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
    assert_equal [ "Le match", "Comment jouer", "Le barème", "Les bonus", "Ce qui compte", "Sans compte", "Ton avis sur le resto", "Un exemple", "Notre promesse", "Aux restaurants" ],
      css_select("article h2").map(&:text)
    assert_select "#match p", "Il y a ceux qui adorent leur speculoos avec le café, et ceux qui rêvent d'autre chose. Stop Speculoos veut être surprise. Love Speculoos veut son biscuit. Les deux ont raison, et aucune ne gagne contre un restaurant."
    assert_select "#match p", "Ici, on ne juge pas les restaurants : on compte les tasses. Chaque visite acceptée rapporte des points à l'équipe de celui ou celle qui l'a faite."
    assert_equal [
      "Choisis ton équipe. Tu peux en changer tous les 30 jours.",
      "Ajoute ta visite et cherche le restaurant dans l'app, par son nom ou avec «#{NBSP}Je suis au restaurant#{NBSP}» : ta position sert sur le moment et n'est jamais gardée. " \
        "S'il n'y est pas, «#{NBSP}Chercher une adresse#{NBSP}» ou «#{NBSP}Chercher autour de moi chez Google#{NBSP}» le trouve chez Google, contacté seulement après ce clic.",
      "Après le repas, prends en photo ta tasse et ce qui l'accompagne. Sans photo, pas de points.",
      "Dis ce qui accompagnait ta boisson. Si tu veux, donne aussi ton avis sur le resto.",
      "L'équipe de modération valide ta visite. Elle rapporte alors ses points, et entre dans la galerie de l'accueil, avec ta photo, le restaurant et ton équipe, sans ton pseudo."
    ], css_select("#play ol li").map(&:text)
    assert_select "#points p", "Une visite acceptée rapporte d'abord ses points de visite, puis ceux du biscuit, selon ton équipe."
    assert_select "#penalty", "Oui, chez Stop Speculoos, un speculoos compte −1 : c'est assumé. Le défi est plus dur (le speculoos est partout), alors le reste du barème penche un peu de ce côté."
    assert_equal [
      "+1 si tu réponds à au moins 3 des 5 questions de «#{NBSP}Ton avis sur le resto#{NBSP}», sans compter «#{NBSP}Je préfère ne pas me prononcer#{NBSP}».",
      "+1 pour un avis écrit d'au moins 30 caractères, relu avec ta visite.",
      "+10 de bienvenue pour ton équipe, à ta première visite acceptée (pas à l'inscription)."
    ], css_select("#bonus li").map(&:text)
    assert_select "#bonus p", "Une visite peut rapporter jusqu'à 9 points, plus 10 de bienvenue la première fois."
    assert_select "#counting li", 5
    assert_select "#counting li", "Une seule visite par jour dans un même restaurant : pour en changer, modifie celle du jour."
    assert_select "#counting li", /la bienvenue part avec elle si c'était ta seule visite/
    assert_select "#counting li", /Il peut passer sous zéro/
    assert_select "#guest p", /elle rapporte 1 point à l'équipe choisie, sans biscuit, sans bonus ni bienvenue\./
    assert_select "#guest p", /Tu cèdes ta photo et ton avis à «#{NBSP}Un p’tit café#{NBSP}\?#{NBSP}» : sans compte, tu ne pourras plus les modifier ni les supprimer\. Une photo où l'on voit une personne est refusée\./
    assert_select "#guest p", /3 visites sans compte par heure au plus, et une par restaurant et par jour\. Ton avis sans compte n'entre pas dans l'avis moyen/
    assert_select "#care p", "Les 5 questions sont facultatives. Tu y réponds par rapport à ce que tu attendais : " \
      "«#{NBSP}Moins bien que ce que j'attendais#{NBSP}», «#{NBSP}Comme je m'y attendais#{NBSP}», «#{NBSP}Mieux que ce que j'attendais#{NBSP}», " \
      "ou «#{NBSP}Je préfère ne pas me prononcer#{NBSP}», choisi d'avance."
    assert_select "#care li", 5
    assert_select "#example p", "Stop Speculoos : autre chose, les questions et un avis écrit, 9 points. Love Speculoos : un speculoos, sans rien d'autre, 5 points. Et si c'est ta première visite acceptée, 10 de plus#{NBSP}!"
    assert_select "#promise p", "On met en avant ce qui est bien fait. On ne retire d'étoile à personne, on ne note pas sans photo et on ne vise personne."
    assert_select "#restaurants p", "Une madeleine maison, un speculoos choisi, un café servi avec le sourire#{NBSP}: tout peut faire gagner un match."
    assert_select "#no-hot-drink h2", "Et si tu ne prends pas de boisson chaude#{NBSP}?"
    assert_select "#no-hot-drink p", "Ce match n'est pas le tien, et on t'aime quand même."
    assert_select "main a.btn[href=?]", sign_up_path
  end

  test "le barème est un tableau avec en-têtes de ligne et de colonne, chaque case détaillée" do
    get rules_path
    assert_equal [ "Avec ta boisson", "Stop Speculoos", "Love Speculoos" ], css_select("table.points-table thead th[scope=col]").map { |cell| cell.text.strip }
    assert_select "table.points-table caption", "Les points d'une visite, selon ce qui accompagnait ta boisson"
    assert_equal [
      [ "Un speculoos", "1 − 1 = 0", "1 + 4 = 5" ], [ "Rien", "1 + 3 = 4", "1 + 0 = 1" ], [ "Autre chose", "1 + 6 = 7", "1 + 0 = 1" ]
    ], table_rows
    assert_select "table.points-table tbody tr[data-row] > th[scope=row]", 3
  end

  test "les chiffres affichés sont lus dans Scoring, GuestLimits et User" do
    points = Scoring::POINTS.merge(visit: 2, welcome: 20, answers: 3, answers_min: 4, comment: 2, comment_min_length: 50, guest_visit: 5,
      biscuit: { "love" => { "speculoos" => 6, "nothing" => 1, "other" => 0 }, "stop" => { "speculoos" => 0, "nothing" => 3, "other" => 8 } })
    with_constants(Scoring, POINTS: points) do
      with_constants(GuestLimits, VISITS_PER_HOUR: 4) do
        with_constants(User, TEAM_CHANGE_DELAY: 45.days) { get rules_path }
      end
    end

    assert_select "#play li", "Choisis ton équipe. Tu peux en changer tous les 45 jours."
    assert_equal [
      [ "Un speculoos", "2 + 0 = 2", "2 + 6 = 8" ], [ "Rien", "2 + 3 = 5", "2 + 1 = 3" ], [ "Autre chose", "2 + 8 = 10", "2 + 0 = 2" ]
    ], table_rows
    assert_select "#penalty", count: 0 # aucun biscuit ne coûte de point
    assert_select "#bonus li", /\A\+3 si tu réponds à au moins 4 des 5 questions/
    assert_select "#bonus li", /\A\+2 pour un avis écrit d'au moins 50 caractères/
    assert_select "#bonus li", /\A\+20 de bienvenue/
    assert_select "#bonus p", "Une visite peut rapporter jusqu'à 15 points, plus 20 de bienvenue la première fois."
    assert_select "#guest p", /elle rapporte 5 points à l'équipe choisie/
    assert_select "#guest p", /4 visites sans compte par heure au plus/
    assert_select "#example p", /autre chose, les questions et un avis écrit, 15 points\. Love Speculoos : un speculoos, sans rien d'autre, 8 points\. .* 20 de plus/
  end

  test "aucun chiffre n'est recopié dans les traductions des règles et du grand match" do
    %i[fr en].each do |locale|
      texts = YAML.load_file(Rails.root.join("config/locales/#{locale}.yml")).fetch(locale.to_s)
      checked = strings(texts.fetch("rules")) + strings(texts.fetch("teams").fetch("change_notice").slice("other")) +
        strings(texts.fetch("grand_match")) + strings(texts.fetch("visits").fetch("guest")) + strings(texts.fetch("visits").fetch("review"))
      assert_operator checked.size, :>, 40
      assert_empty checked.grep(/\d|\b(?:trois|cinq|sept|neuf|dix|trente|soixante|quarante|moitié|two|three|five|nine|ten|thirty|sixty|forty|half)\b/i), locale
    end
  end

  test "les règles s'affichent en anglais selon Accept-Language" do
    get rules_path, headers: { "Accept-Language" => "en-US,en;q=0.9" }
    assert_response :success
    assert_select "h1", "The match rules"
    assert_select "nav a[href=?]", rules_path, "Rules"
    assert_equal [ [ "A speculoos", "1 − 1 = 0", "1 + 4 = 5" ], [ "Nothing", "1 + 3 = 4", "1 + 0 = 1" ], [ "Something else", "1 + 6 = 7", "1 + 0 = 1" ] ], table_rows
    assert_select "#bonus p", "A visit can earn up to 9 points, plus 10 welcome points the first time."
    assert_select "#care p", /compared with what you expected: “Worse than I expected”, “As I expected”, “Better than I expected”, or “I'd rather not say”/
    assert_select "#example p", "Stop Speculoos: something else, the questions and a written review, 9 points. Love Speculoos: a speculoos, nothing else, 5 points. And if it's your first approved visit, 10 more!"
    assert_select "#counting li", "Only one visit a day in the same restaurant: to change it, edit today's visit."
    assert_select "#guest p", /it earns 1 point for the chosen team, with no biscuit, bonus or welcome points\./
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
