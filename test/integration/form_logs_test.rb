require "test_helper"

# Paramètres filtrés dans les journaux (config/initializers/filter_parameter_logging.rb).
# Une requête de chaque type de formulaire, avec le niveau de journal de la production.
class FormLogsTest < ActionDispatch::IntegrationTest
  EMAIL = "zinzolin@example.com".freeze
  USERNAME = "zorglubette".freeze
  COMMENT = "Commentaire tres reconnaissable".freeze
  FILENAME = "fichier-reconnaissable.png".freeze
  RESTAURANT = { name: "Chez Quetzalcoatl", address: "42 impasse du Zeppelin, 44000 Nantes, France", latitude: "47.123456", longitude: "-1.654321",
                 google_place_id: "ChIJPlaceReconnaissable" }.freeze
  QUERY = "Quetzalville".freeze
  ANSWERS = { accompaniment: "other", accompaniment_rating: "3", enthusiasm: "2", atmosphere: "1", welcome: "3", attentiveness: "2", ending: "1" }.freeze

  test "inscription : ni l'adresse ni la case de l'âge" do
    logs = capture_logs do
      post sign_up_path, params: { user: { email: EMAIL, age_confirmed: "1" } }
    end
    assert_response :redirect
    assert_filtered logs, %w[email age_confirmed]
    assert_not_includes logs, EMAIL
  end

  test "activation : ni le pseudo ni l'équipe" do
    carole = users(:carole)
    logs = capture_logs do
      patch activate_path, params: { token: carole.generate_token_for(:activation),
        user: { username: USERNAME, password: FIXTURE_PASSWORD, password_confirmation: FIXTURE_PASSWORD, team: "love" } }
    end
    assert_equal USERNAME, carole.reload.username
    assert_filtered logs, %w[username team]
    assert_not_includes logs, USERNAME
  end

  test "changement d'équipe : pas l'équipe" do
    sign_in_as users(:alice)
    logs = capture_logs { patch team_path, params: { user: { team: "love" } } }
    assert_filtered logs, %w[team]
  end

  test "visite avec un restaurant nouveau : ni nom, ni adresse, ni position, ni lieu de Google" do
    sign_in_as users(:alice)
    logs = capture_logs do
      assert_difference(-> { Restaurant.count }, Visit::PhotoFile.vips_available? ? 1 : 0) do
        post visits_path, params: { restaurant: RESTAURANT, visit: ANSWERS.merge(comment: COMMENT, new_photos: [ photo ]) }
      end
    end
    assert_filtered logs, %w[name address latitude longitude google_place_id comment]
    RESTAURANT.each_value { |value| assert_not_includes logs, value }
    assert_not_includes logs, COMMENT
    assert_equal "pays-de-la-loire", Restaurant.find_by(google_place_id: RESTAURANT[:google_place_id])&.region if Visit::PhotoFile.vips_available?
  end

  test "recherche d'un restaurant et lieu de Google : ni le texte cherché, ni l'identifiant, ni la position, même dans l'adresse demandée" do
    sign_in_as users(:alice)
    logs = capture_logs do
      get new_visit_path, params: { q: QUERY, page: "2" }
      post restaurant_place_path, params: RESTAURANT.slice(:google_place_id, :latitude, :longitude)
    end
    assert_filtered logs, %w[q google_place_id latitude longitude]
    assert_not_includes logs, QUERY
    RESTAURANT.slice(:google_place_id, :latitude, :longitude).each_value { |value| assert_not_includes logs, value }
    assert_includes logs, %("page" => "2")
    assert_match %r{Started GET "/visits/new\?q=\[FILTERED\]&page=2"}, logs
    assert_includes logs, %(Started POST "/restaurants/place" for)
  end

  test "« Je suis au restaurant » : ni la position ni la précision, en POST, jamais dans l'adresse demandée" do
    sign_in_as users(:alice)
    position = { latitude: "47.1234", longitude: "-1.6543", accuracy: "37" }
    logs = capture_logs { post nearby_restaurants_path, params: position }
    assert_response :success
    assert_filtered logs, %w[latitude longitude accuracy]
    position.each_value { |value| assert_not_includes logs, value }
    assert_includes logs, %(Started POST "/restaurants/nearby" for)
  end

  test "ajout et modification d'une visite : ni réponses, ni commentaire, ni fichiers ; les identifiants restent" do
    sign_in_as users(:alice)
    restaurant = restaurants(:nouveau)
    visit = visits(:petit_cafe_alice)

    logs = capture_logs do
      post restaurant_visits_path(restaurant), params: { visit: ANSWERS.merge(comment: COMMENT, new_photos: [ photo ]) }
      patch visit_path(visit), params: { visit: ANSWERS.merge(comment: COMMENT, new_photos: [ photo ], removed_photo_ids: [ "987654" ]) }
    end

    assert_filtered logs, [ *ANSWERS.keys.map(&:to_s), "comment", "new_photos" ]
    assert_not_includes logs, COMMENT
    assert_not_includes logs, FILENAME.delete_suffix(".png")
    assert_includes logs, %("restaurant_id" => "#{restaurant.id}")
    assert_includes logs, %("id" => "#{visit.id}")
    assert_includes logs, %("removed_photo_ids" => ["987654"])
  end

  test "visite refusée : motifs, format, dimensions et taille de la photo, sans nom de fichier ni saisie" do
    require_vips
    sign_in_as users(:alice)
    huge = Vips::Image.black(13_001, 5000).jpegsave_buffer

    logs = capture_logs do
      post restaurant_visits_path(restaurants(:nouveau)), params: { visit: ANSWERS.merge(comment: COMMENT, new_photos: [ upload(huge, FILENAME, "image/jpeg") ]) }
      post restaurant_visits_path(restaurants(:nouveau)), params: { visit: ANSWERS.except(:accompaniment).merge(comment: COMMENT, new_photos: [ photo ]) }
    end

    assert_response :unprocessable_entity
    assert_match(/\[photos\] refusée : too_many_pixels \(jpeg, 13001×5000, 0[.,]\d+ Mo\)/, logs)
    assert_includes logs, "[visites] formulaire refusé : photos:too_many_pixels"
    assert_includes logs, "[visites] formulaire refusé : accompaniment:"
    assert_not_includes logs, COMMENT
    assert_not_includes logs, FILENAME.delete_suffix(".png")
  end

  test "chaque question du barème est filtrée" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    Scoring::QUESTIONS.each { |question| assert_equal "[FILTERED]", filter.filter_param(question.to_s, "2"), question }
  end

  test "les noms proches des champs filtrés restent lisibles" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    params = { "restaurant_id" => "12", "id" => "34", "emoji" => "x", "version" => "v" }
    assert_equal params, filter.filter(params)
  end

  private

  # Une vraie image quand libvips est là (toujours en CI), pour suivre l'envoi jusqu'au bout ;
  # sinon des octets quelconques, dont les paramètres sont journalisés de la même façon.
  def photo
    upload(Visit::PhotoFile.vips_available? ? different_image : "octets", FILENAME)
  end

  # Chaque clé apparaît dans les paramètres, et toujours masquée.
  def assert_filtered(logs, keys)
    parameters = logs.lines.grep(/Parameters: /).join
    keys.each do |key|
      values = parameters.scan(/"#{key}" => (\S{1,12})/).flatten
      assert_not_empty values, "#{key} absent des paramètres"
      assert values.all? { |value| value.start_with?('"[FILTERED]') }, "#{key} n'est pas masqué"
    end
  end

  def capture_logs
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io, level: :info)
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end
end
