require "test_helper"

# Mentions légales, données personnelles et pied de page.
class LegalPagesTest < ActionDispatch::IntegrationTest
  PRIVACY_ROWS = %w[account content guest_visits reactions restaurants photo_reports sessions logs rate_limits failed_emails moderation].freeze

  test "les mentions légales en français" do
    get "/mentions-legales"
    assert_response :success
    assert_equal "/mentions-legales", legal_notice_path
    assert_select "title", "Mentions légales"
    assert_select "body.kermesse article.box h1", "Mentions légales"
    assert_equal [ "Éditeur", "Hébergeur", "Photos et sauvegardes", "Contact, signalement et droit de réponse" ], css_select("article h2").map(&:text)
    assert_select "#publisher p", "Site édité par un particulier, à titre non professionnel. Son identité est connue de l'hébergeur (loi du 21 juin 2004, article 1-1)."
    assert_select "#host p", "netcup GmbH, Emmy-Noether-Straße 10, 76131 Karlsruhe, Allemagne, +49 721 7540755-0."
    assert_select "#storage p", "Stockées par Amazon Web Services, région Stockholm (Suède)."
    assert_select "#legal-contact a[href=?]", "mailto:#{ApplicationHelper::CONTACT_EMAIL}", ApplicationHelper::CONTACT_EMAIL
    assert_select "#rights-owners", /les photos et les commentaires restent à ceux qui les publient\./
    assert_no_match controller_name_pattern, response.body
  end

  test "les mentions légales en anglais" do
    get legal_notice_path, headers: { "Accept-Language" => "en" }
    assert_select "h1", "Legal notice"
    assert_select "#host p", /netcup GmbH.*Germany/
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "les données personnelles en français" do
    get "/donnees-personnelles"
    assert_response :success
    assert_equal "/donnees-personnelles", privacy_path
    assert_select "title", "Données personnelles"
    assert_select "body.kermesse article.box h1", "Données personnelles"
    assert_select "#summary p", "On garde le minimum, sans publicité ni traceur, et tu peux supprimer ton compte toi-même\u00a0; si tu ne peux pas (compte suspendu, jamais activé ou dernier admin), écris-nous."
    assert_select "#controller p", "PrY, #{ApplicationHelper::CONTACT_EMAIL}."
    assert_select "#monitoring", "Pour repérer les pannes et les lenteurs, le serveur envoie les erreurs, les durées et des journaux techniques, sans ton e-mail, ton adresse IP, ton compte ni le texte de tes notes, à un outil de suivi que nous hébergeons ; ces données sont gardées 30 jours, puis jusqu'à 30 jours de plus dans les sauvegardes."
    assert_equal [ "Ce qu'on garde", "Pourquoi", "Base", "Combien de temps" ], css_select(".data-table thead th[scope=col]").map(&:text)
    assert_equal [
      "jusqu'à la suppression du compte ; jamais activé : 30 jours",
      "jusqu'à ce que tu les supprimes", "gardées : tu nous les cèdes, sans compte ni lien pour les supprimer ; pour l'une des tiennes, écris-nous à contact@k-fe.fr pour la faire supprimer. Refusées : supprimées avec leur photo après 30 jours",
      "jusqu'à ce que tu les retires (possible tant que le contenu est publié), ou jusqu'à la suppression de ton compte, de la visite ou du restaurant",
      "gardés, sans ton nom après la suppression du compte",
      "jusqu'à leur traitement par l'équipe ou à la disparition de la photo\u00a0; sans ton nom après la suppression du compte",
      "14 jours sans visite, 60 jours au plus",
      "30 jours au plus",
      "environ 2 semaines, parfois un peu plus",
      "30 jours, parfois un jour de plus",
      "1 an\u00a0; gardées avec le numéro de l'admin ou du compte visé, sans nom, même après sa suppression"
    ], retention_cells
    assert_equal PRIVACY_ROWS, css_select(".data-table tbody tr[data-row]").map { |row| row["data-row"] }
    { "restaurants" => "Restaurants ajoutés", "photo_reports" => "Signalements de photos" }.each do |row, what|
      assert_select "tr[data-row=#{row}] th", what
      assert_select "tr[data-row=#{row}] .data-value", "le match et la modération"
      assert_select "tr[data-row=#{row}] .data-value", "le service que tu demandes"
    end
    assert_select "tr[data-row=guest_visits] th", "Visites sans compte : équipe choisie, réponses, avis écrit, photo ; jusqu'à leur modération, une empreinte de l'adresse IP faite avec une clé secrète"
    assert_equal 30.days, Visit::REJECTED_GUEST_RETENTION
    assert_select "tr[data-row=rate_limits] th", "Adresse IP, empreinte de l'e-mail saisi, numéro de compte (limites d'essais et de pages vues) ; pour les visites sans compte, seulement une empreinte de l'adresse IP, faite avec une clé secrète"
    assert_select "#recipients p", /OpenStreetMap \(OpenStreetMap Foundation, Royaume-Uni\u00a0; ton adresse IP, quand la carte s'affiche\)/
    assert_select "#transfers p", /OpenStreetMap Foundation est au Royaume-Uni\. Infomaniak est en Suisse\./
    assert_select "tr[data-row=failed_emails] th", "E-mails dont l'envoi a échoué (adresse chiffrée)"
    assert_select "tr[data-row=failed_emails] .data-value", "comprendre les pannes"
    assert_select "tr[data-row=failed_emails] .data-value", "intérêt légitime"
    assert_select "#contact-recipients", "Messages à #{ApplicationHelper::CONTACT_EMAIL}\u00a0: Infomaniak (Suisse) et Google (boîte du responsable)\u00a0; gardés le temps de traiter ta demande, 1 an au plus."
    assert_select "tr[data-row=rate_limits] .data-value", "éviter les abus"
    assert_select "#recipients p", /Hatchbox \(GoRails, LLC, États-Unis\u00a0; pilotage du serveur\)/
    assert_select "#backups p", /jusqu'à leur effacement\. Les adresses IP, empreintes d'e-mail et numéros de compte des limites d'essais y sont aussi\./
    assert_select ".data-table tbody tr[data-row] > th[scope=row]", PRIVACY_ROWS.size
    assert_select "#age p", "Il faut avoir 15 ans ou plus."
    assert_select "#backups p", /gardées 30 jours, parfois un peu plus/
    assert_select "#cookie p", "Un seul, pour rester connecté et protéger les formulaires ; il retient aussi, jusqu'à l'activation de ton compte, l'équipe proposée par une page d'équipe. Pas de bandeau, aucun traceur."
    assert_select "#your-rights a[href=?]", "mailto:#{ApplicationHelper::CONTACT_EMAIL}"
    assert_select "#your-rights a[href=?]", "https://www.cnil.fr", "cnil.fr"
  end

  test "les données personnelles en anglais" do
    get privacy_path, headers: { "Accept-Language" => "en" }
    assert_select "h1", "Personal data"
    assert_select "#controller p", "PrY, #{ApplicationHelper::CONTACT_EMAIL}."
    assert_equal [
      "until the account is deleted; never activated: 30 days", "until you delete them", "kept: you give them to us, with no account or link to delete them; for one of yours, write to us at contact@k-fe.fr to have it deleted. Rejected: deleted with their photo after 30 days",
      "until you remove them (possible while the content is published), or until your account, the visit or the restaurant is deleted",
      "kept, without your name after the account is deleted",
      "until the team handles them or the photo is gone; without your name after the account is deleted",
      "14 days without a visit, 60 days at most", "30 days at most",
      "about 2 weeks, sometimes a little longer", "30 days, sometimes one day more",
      "1 year; kept with the number of the admin or of the account concerned, without a name, even after the account is deleted"
    ], retention_cells
    assert_select "#recipients p", /Hatchbox \(GoRails, LLC, United States; server management\)/
    assert_select "#recipients p", /OpenStreetMap \(OpenStreetMap Foundation, United Kingdom;/
    assert_select "#contact-recipients", /Infomaniak \(Switzerland\) and Google .* 1 year at most\./
    assert_select "#backups p", /The IP addresses, email fingerprints and account numbers used for attempt limits are in them too\./
    assert_select "#transfers p", /Infomaniak is in Switzerland\./
    assert_select "#age p", "You must be 15 or older."
    assert_select "#monitoring", "To spot outages and slowdowns, the server sends errors, timings and technical logs, without your email, your IP address, your account or the text of your notes, to a monitoring tool that we host ourselves; this data is kept for 30 days, then up to 30 days more in backups."
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "les durées et l'âge sont lus dans le code" do
    with_constants(PurgeFailedJobsJob, RETENTION: 23.days) do
      with_constants(User, ACTIVATION_DELAY: 11.days, MINIMUM_AGE: 17) do
        with_constants(UserSession, IDLE_LIMIT: 12.days, AGE_LIMIT: 13.days) do
          with_constants(ModerationAction, RETENTION: 2.years) do
            with_constants(PagesHelper, HOSTING_RETENTION: { server_logs: 21.days, database_backups: 22.days, monitoring: 24.days, monitoring_backups: 25.days }, RATE_LIMIT_IP_RETENTION: 3.weeks, CONTACT_RETENTION: 4.months) do
              get privacy_path
              assert_equal [
                "jusqu'à la suppression du compte ; jamais activé : 11 jours", "jusqu'à ce que tu les supprimes", "gardées : tu nous les cèdes, sans compte ni lien pour les supprimer ; pour l'une des tiennes, écris-nous à contact@k-fe.fr pour la faire supprimer. Refusées : supprimées avec leur photo après 30 jours",
                "jusqu'à ce que tu les retires (possible tant que le contenu est publié), ou jusqu'à la suppression de ton compte, de la visite ou du restaurant",
                "gardés, sans ton nom après la suppression du compte",
                "jusqu'à leur traitement par l'équipe ou à la disparition de la photo\u00a0; sans ton nom après la suppression du compte",
                "12 jours sans visite, 13 jours au plus", "21 jours au plus", "environ 3 semaines, parfois un peu plus", "23 jours, parfois un jour de plus", "2 ans\u00a0; gardées avec le numéro de l'admin ou du compte visé, sans nom, même après sa suppression"
              ], retention_cells
              assert_select "#age p", "Il faut avoir 17 ans ou plus."
              assert_select "#contact-recipients", /ta demande, 4 mois au plus\./
              assert_select "#backups p", /gardées 22 jours,/
              assert_select "#monitoring", /gardées 24 jours, puis jusqu'à 25 jours de plus/
            end
          end
          get sign_up_path
          assert_select "label[for=user_age_confirmed]", "J'ai 17 ans ou plus"
        end
      end
    end
  end

  test "la durée des adresses IP des limites d'essais est celle de Solid Cache" do
    options = YAML.load(ERB.new(Rails.root.join("config/cache.yml").read).result, aliases: true).fetch("production").fetch("store_options")
    assert_not options.key?("max_age"), "max_age est fixé : le reporter sur la page des données personnelles"
    assert_equal SolidCache::Store.new({}).max_age, PagesHelper::RATE_LIMIT_IP_RETENTION.to_i
  end

  # La page dit les décisions gardées avec un numéro de compte, sans nom, après sa suppression.
  test "le journal de modération n'a que des numéros, sans lien qui l'efface avec un compte" do
    assert_equal %w[action admin_id created_at id subject_id subject_type], ModerationAction.column_names.sort
    assert_empty ModerationAction.connection.foreign_keys(ModerationAction.table_name)
  end

  test "aucun chiffre n'est recopié dans les traductions des données personnelles ni de l'âge" do
    %w[fr en].each do |locale|
      texts = YAML.load_file(Rails.root.join("config/locales/#{locale}.yml")).fetch(locale)
      checked = strings(texts.dig("legal", "privacy")) + [ texts.dig("auth", "age_confirmation"),
        texts.dig("activerecord", "errors", "models", "user", "attributes", "base", "age_not_confirmed") ]
      assert_operator checked.size, :>, 25
      assert_empty checked.grep(/\d/), locale
    end
  end

  test "pied de page sur les pages publiques, connectées et d'administration, hors du contenu" do
    assert_footer_on root_path, restaurant_path(restaurants(:bistrot)), rules_path, sign_in_path, sign_up_path, new_password_reset_path,
      activate_path, new_password_path, legal_notice_path, privacy_path

    sign_in_as users(:alice)
    assert_footer_on account_path, visits_path, new_visit_path(q: "Café")
    delete sign_out_path

    sign_in_as users(:diane)
    assert_footer_on admin_visits_path
  end

  test "pied de page en anglais, et page affichée signalée" do
    get privacy_path, headers: { "Accept-Language" => "en" }
    assert_equal [ "Legal notice", "Personal data", "Contact" ], css_select("footer nav a").map(&:text)
    assert_select "footer a[aria-current=page][href=?]", privacy_path
  end

  test "pas de pied de page dans les e-mails" do
    mail = UserMailer.activation(users(:carole))
    [ mail.html_part, mail.text_part ].each do |part|
      assert_no_match %r{#{legal_notice_path}|#{privacy_path}|#{ApplicationHelper::CONTACT_EMAIL}}, part.body.to_s
    end
  end

  test "l'adresse de contact et le pseudonyme ne sont écrits qu'à un endroit" do
    files = Rails.root.glob("{app,config}/**/*.{rb,erb,yml,js}")
    assert_equal [ "app/helpers/application_helper.rb" ],
      files.select { |file| file.read.include?(ApplicationHelper::CONTACT_EMAIL) }.map { |file| file.relative_path_from(Rails.root).to_s }
    %w[fr en].each do |locale|
      assert_equal 1, Rails.root.join("config/locales/#{locale}.yml").read.scan(controller_name_pattern).size, locale
    end
  end

  # Le nom du titulaire des droits, lu dans LICENSE pour ne pas l'écrire ici.
  test "le nom de l'auteur n'est ni dans les vues, les e-mails, les traductions, ni dans les pages" do
    owner = Rails.root.join("LICENSE").read[/^Copyright © \d{4} (.+?)\./, 1]
    assert owner, "titulaire introuvable dans LICENSE"
    pattern = /\b(?:#{owner.split.map { |word| Regexp.escape(word) }.join("|")})\b/i

    files = Rails.root.glob("{app/{views,mailers,helpers,controllers,models,jobs,javascript},config/locales,public}/**/*.{rb,erb,js,html,json,svg,txt,yml}")
    assert_operator files.size, :>, 50
    assert_empty files.select { |file| file.read.match?(pattern) }.map { |file| file.relative_path_from(Rails.root).to_s }

    %w[fr en].each do |locale|
      [ root_path, legal_notice_path, privacy_path, sign_up_path ].each do |path|
        get path, headers: { "Accept-Language" => locale }
        assert_no_match pattern, response.body, [ locale, path ].inspect
      end
    end
  end

  private

  def controller_name_pattern
    /\b#{Regexp.escape(I18n.t("legal.privacy.controller_name"))}\b/
  end

  def retention_cells
    css_select(".data-table td[data-column=duration] .data-value").map(&:text)
  end

  def assert_footer_on(*paths)
    paths.each do |path|
      get path
      assert_response :success, path
      assert_select "body > footer", { count: 1 }, path
      assert_select "main footer", count: 0
      assert_select "footer a[href=?]", legal_notice_path, "Mentions légales"
      assert_select "footer a[href=?]", privacy_path, "Données personnelles"
      assert_select "footer a[href=?]", "mailto:#{ApplicationHelper::CONTACT_EMAIL}", "Contact"
    end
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
