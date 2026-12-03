require "test_helper"

# Une requête mal formée est refusée (4xx), sans erreur du serveur ni rien d'écrit.
class MalformedRequestsTest < ActionDispatch::IntegrationTest
  FORGED_IP = { "REMOTE_ADDR" => "127.0.0.1", "HTTP_X_FORWARDED_FOR" => "198.51.100.1", "HTTP_CLIENT_IP" => "203.0.113.9" }.freeze

  test "caractère nul dans un texte, où qu'il soit" do
    activation, reset = users(:carole).generate_token_for(:activation), users(:alice).generate_token_for(:password_reset)
    get "/restaurants", params: { q: "a\0" }
    assert_response :bad_request
    get "/visits/1%00"
    assert_response :bad_request
    post sign_in_path, params: { email: "ali\0ce@example.com", password: "x" }
    assert_response :bad_request
    patch activate_path, params: { token: activation, user: { username: "ca\0role", password: "assez-long", password_confirmation: "assez-long", team: "stop" } }
    assert_response :bad_request
    patch new_password_path, params: { token: reset, user: { password: "tout\0nouveau", password_confirmation: "tout\0nouveau" } }
    assert_response :bad_request

    sign_in_as users(:alice)
    visit = counted_visit(users(:alice), restaurants(:nouveau))
    assert_nothing_written do
      post visits_path, params: { restaurant: restaurant(name: "Le\0Café"), visit: { accompaniment: "nothing" } }
      assert_response :bad_request
      post visits_path, params: { restaurant: restaurant(address: "1 rue\0"), visit: { accompaniment: "nothing" } }, as: :json
      assert_response :bad_request
      post visits_path, params: { restaurant: restaurant(google_place_id: "ChIJ\0"), visit: { accompaniment: "nothing" } }
      assert_response :bad_request
      get new_visit_path, params: { q: "Ly\0on" }
      assert_response :bad_request
      patch visit_path(visit), params: { visit: { accompaniment: "nothing", comment: "a\0b" } }
      assert_response :bad_request
      patch visit_path(visit), params: { visit: { removed_photo_ids: [ "1", "a\0" ] } }
      assert_response :bad_request
      put visit_reaction_path(visits(:petit_cafe_bob)), params: { emoji: "👍\0" }
      assert_response :bad_request
    end
  end

  test "texte, liste ou nombre à la place d'une structure" do
    tokens = { activate_path => users(:carole).generate_token_for(:activation), new_password_path => users(:alice).generate_token_for(:password_reset) }
    [ "x", [ "x" ], 5 ].each do |value|
      %i[json form].each do |format|
        tokens.each do |path, token|
          send_request(:patch, path, { token: token, user: value }, format)
          assert_response :bad_request, [ path, value, format ].inspect
        end
        send_request(:post, sign_up_path, { user: value }, format)
        assert_response :bad_request
      end
    end

    sign_in_as users(:alice)
    visit = counted_visit(users(:alice), restaurants(:nouveau))
    assert_nothing_written do
      [ "x", [ "x" ], 5 ].each do |value|
        %i[json form].each do |format|
          send_request(:post, visits_path, { restaurant: value, visit: { accompaniment: "nothing" } }, format)
          assert_response :bad_request, [ value, format ].inspect
          send_request(:post, visits_path, { restaurant: restaurant, visit: value }, format)
          assert_response :bad_request, [ value, format ].inspect
          send_request(:post, restaurant_visits_path(restaurants(:bistrot)), { visit: value }, format)
          assert_response :bad_request, [ value, format ].inspect
          send_request(:patch, visit_path(visit), { visit: value }, format)
          assert_response :bad_request, [ value, format ].inspect
          send_request(:patch, team_path, { user: value }, format)
          assert_response :bad_request, [ value, format ].inspect
        end
      end
    end
  end

  test "valeurs d'un autre type que le texte, en JSON" do
    tokens = { activate_path => users(:carole).generate_token_for(:activation), new_password_path => users(:alice).generate_token_for(:password_reset) }
    [ 12_345_678, 1.5, true, nil, [ "assez-long" ], { a: "assez-long" } ].each do |value|
      tokens.each do |path, token|
        patch path, params: { token: token, user: { username: "carole", password: value, password_confirmation: value, team: "stop" } }, as: :json
        assert_client_error [ path, value ]
        patch path, params: { token: value, user: { password: "assez-long", password_confirmation: "assez-long" } }, as: :json
        assert_includes 300..499, response.status
      end
      patch activate_path, params: { token: tokens[activate_path], user: { username: value, password: "assez-long", team: value } }, as: :json
      assert_client_error value
      post sign_in_path, params: { email: value, password: value }, as: :json
      assert_client_error value
      post sign_up_path, params: { user: { email: value } }, as: :json
      assert_client_error value
      post password_resets_path, params: { email: value }, as: :json
      assert_redirected_to root_path
    end
    assert_not users(:carole).reload.activated?
    assert users(:alice).reload.authenticate(FIXTURE_PASSWORD)

    sign_in_as users(:alice)
    assert_nothing_written do
      [ true, nil, [ "x" ], { a: "x" } ].each do |value|
        post visits_path, params: { restaurant: restaurant(name: "Le Café", latitude: value, google_place_id: value), visit: { accompaniment: "nothing" } }, as: :json
        assert_client_error value
        get new_visit_path, params: { q: value, page: value }, as: :json
        assert_includes [ 200, 400, 406 ], response.status, value.inspect
        post restaurant_visits_path(restaurants(:bistrot)),
          params: { visit: { accompaniment: value, accompaniment_rating: value, enthusiasm: value, comment: value, new_photos: value, removed_photo_ids: value } }, as: :json
        assert_client_error value
        put visit_reaction_path(visits(:petit_cafe_bob)), params: { emoji: value }, as: :json
        assert_client_error value
        patch team_path, params: { user: { team: value } }, as: :json
        assert_client_error value
      end
    end
  end

  test "formulaire refusé, demandé dans un format qu'il n'a pas" do
    [ "application/json", "text/vnd.turbo-stream.html", "image/png" ].each do |accept|
      headers = { "Accept" => accept }
      post sign_in_path, params: { email: "alice@example.com", password: "mauvais" }, headers: headers
      assert_response :not_acceptable, accept
      post sign_up_path, params: { user: { email: "x" } }, headers: headers
      assert_response :not_acceptable, accept
      patch activate_path, params: { token: users(:carole).generate_token_for(:activation), user: { password: "x" } }, headers: headers
      assert_response :not_acceptable, accept
      patch new_password_path, params: { token: users(:alice).generate_token_for(:password_reset), user: { password: "x" } }, headers: headers
      assert_response :not_acceptable, accept
    end
    [ sign_in_path, sign_up_path, rules_path, activate_path, new_password_path, root_path ].each do |path|
      get path, headers: { "Accept" => "image/png" }
      assert_response :not_acceptable, path
    end

    sign_in_as users(:alice)
    [ "application/json", "image/png" ].each do |accept|
      post visits_path, params: { restaurant: { name: "" }, visit: { comment: "x" } }, headers: { "Accept" => accept }
      assert_response :not_acceptable, accept
      post restaurant_visits_path(restaurants(:bistrot)), params: { visit: { comment: "x" } }, headers: { "Accept" => accept }
      assert_response :not_acceptable, accept
    end
  end

  test "un formulaire refusé reste affiché pour Turbo et pour un client sans préférence" do
    [ "text/vnd.turbo-stream.html, text/html, application/xhtml+xml", "*/*", "text/html", nil ].each do |accept|
      post sign_in_path, params: { email: "alice@example.com", password: "mauvais" }, headers: { "Accept" => accept }
      assert_response :unprocessable_entity, accept.inspect
      assert_equal "text/html", response.media_type
      assert_select "form[action=?]", sign_in_path
    end
  end

  test "un gabarit HTML manquant reste une erreur du serveur" do
    with_method(PagesController, :rules, -> { render "pages/absent" }) do
      assert_raises(ActionView::MissingTemplate) { get rules_path }
    end
  end

  test "les pages s'affichent en HTML pour un client sans préférence" do
    [ root_path, restaurants_path, restaurant_path(restaurants(:bistrot)), visit_path(visits(:petit_cafe_alice)), rules_path, sign_in_path ].each do |path|
      [ { "Accept" => "*/*" }, { "Accept" => nil }, {} ].each do |headers|
        get path, headers: headers
        assert_response :success, [ path, headers ].inspect
        assert_equal "text/html", response.media_type
      end
    end
  end

  test "format qui n'est pas un texte" do
    [ "format[]=json", "format[a]=json" ].each do |query|
      get "#{root_path}?#{query}"
      assert_includes 200..499, response.status, query
      get "/sign_in?#{query}"
      assert_includes 200..499, response.status, query
    end
  end

  test "adresses de client contradictoires : 400" do
    [ FORGED_IP, FORGED_IP.except("HTTP_CLIENT_IP").merge("HTTP_FORWARDED" => "for=203.0.113.9") ].each do |headers|
      [ root_path, sign_in_path, "/up", "/absente" ].each do |path|
        get path, headers: headers
        assert_response :bad_request, path
      end
      post sign_in_path, params: { email: "alice@example.com", password: FIXTURE_PASSWORD }, headers: headers
      assert_response :bad_request
      assert_nil signed_in_user if request.env["rack.session"]
    end

    get root_path, headers: FORGED_IP.merge("HTTP_CLIENT_IP" => "198.51.100.1")
    assert_response :success
  end

  private

  def restaurant(**attributes)
    { name: "Le Café", address: "1 rue des Arts", latitude: 45, longitude: 4 }.merge(attributes)
  end

  def send_request(method, path, params, format)
    format == :json ? send(method, path, params: params, as: :json) : send(method, path, params: params)
  end

  def assert_client_error(message)
    assert_includes 400..499, response.status, message.inspect
  end

  def assert_nothing_written(&)
    assert_no_difference([ "Restaurant.count", "Visit.count", "Reaction.count" ], &)
  end
end
