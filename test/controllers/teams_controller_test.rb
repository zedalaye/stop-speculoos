require "test_helper"

class TeamsControllerTest < ActionDispatch::IntegrationTest
  test "réservé aux personnes connectées" do
    patch team_path, params: { user: { team: "love" } }
    assert_redirected_to sign_in_path
  end

  test "l'ancienne adresse de « Mon équipe » mène à « Mon compte »" do
    get "/team"
    assert_redirected_to account_path
    assert_response :moved_permanently
  end

  test "sans équipe : le premier choix est immédiat" do
    users(:alice).update_columns(team: nil, team_chosen_at: nil)
    sign_in_as users(:alice)
    get account_path
    assert_select "nav a[href=?]", account_path
    assert_select "#current-team", count: 0
    assert_select "form[action=?] fieldset input[type=radio][name='user[team]']:not([checked])", team_path, count: 2

    freeze_time do
      patch team_path, params: { user: { team: "love" } }
      assert_redirected_to account_path
      assert_equal [ "love", Time.current ], users(:alice).reload.values_at(:team, :team_chosen_at)
    end
    follow_redirect!
    assert_select "#current-team", "Tu es dans l'équipe Love Speculoos."
  end

  test "le choix d'équipe montre le nom, le slogan et l'argument de chaque équipe" do
    users(:alice).update_columns(team: nil, team_chosen_at: nil)
    sign_in_as users(:alice)
    get account_path
    assert_select "label.team-card-stop", text: /Stop Speculoos\s+« Surprenez-moi ! »\s+Tout, sauf toujours le même biscuit\./
    assert_select "label.team-card-love", text: /Love Speculoos\s+« Touche pas à mon speculoos ! »\s+Un café sans speculoos, c'est pas pareil\./
  end

  test "changement trop tôt : refus avec la date, dans les deux langues" do
    users(:alice).update_columns(team_chosen_at: Time.utc(2026, 11, 10, 15))
    travel_to Time.utc(2026, 12, 9, 23, 59) do
      sign_in_as users(:alice)
      { "fr" => "Tu pourras changer d'équipe le 10/12/2026.", "en" => "You can change teams on #{I18n.l(Date.new(2026, 12, 10), format: :visit, locale: :en)}." }.each do |locale, message|
        get account_path, headers: { "Accept-Language" => locale }
        assert_select "#team-locked", message
        assert_select "#team form", count: 0

        patch team_path, params: { user: { team: "love" } }, headers: { "Accept-Language" => locale }
        assert_response :unprocessable_entity
        assert_equal [ message ], css_select("[role=alert] li").map(&:text)
        assert_select "#current-team", text: /Stop/
        assert_equal "stop", users(:alice).reload.team
        assert_no_match(/translation[ _]missing/i, response.body)
      end
    end

    travel_to Time.utc(2026, 12, 10, 0, 1) do
      sign_in_as users(:alice)
      patch team_path, params: { user: { team: "love" } }
      assert_redirected_to account_path
      assert_equal "love", users(:alice).reload.team
      patch team_path, params: { user: { team: "stop" } }
      assert_response :unprocessable_entity
    end
  end

  test "choisir la même équipe ne repousse pas l'échéance" do
    sign_in_as users(:alice)
    assert_no_changes -> { users(:alice).reload.team_chosen_at } do
      patch team_path, params: { user: { team: "stop" } }
      assert_redirected_to account_path
    end
  end

  test "équipe absente ou inconnue : refus" do
    users(:alice).update_columns(team_chosen_at: 31.days.ago)
    sign_in_as users(:alice)
    [ "", "autre" ].each do |team|
      patch team_path, params: { user: { team: team } }
      assert_response :unprocessable_entity
      assert_equal [ "Choisis ton équipe." ], css_select("[role=alert] li").map(&:text)
    end
    [ {}, { user: { team: [ "love" ] } }, { user: { admin: true } }, { user: { team: "stop\0" } } ].each do |params|
      patch team_path, params: params
      assert_response :bad_request
    end
    assert_equal "stop", users(:alice).reload.team
  end

  test "seule l'équipe change" do
    users(:alice).update_columns(team_chosen_at: 31.days.ago)
    sign_in_as users(:alice)
    patch team_path, params: { user: { team: "love", admin: true, team_chosen_at: 1.year.ago } }
    assert_not users(:alice).reload.admin?
    assert_in_delta Time.current, users(:alice).team_chosen_at, 1.minute
  end

  test "réinitialiser son mot de passe ne demande pas d'équipe" do
    users(:alice).update_columns(team: nil, team_chosen_at: nil)
    patch new_password_path, params: { token: users(:alice).generate_token_for(:password_reset), user: { password: "tout-nouveau", password_confirmation: "tout-nouveau" } }
    assert_redirected_to sign_in_path
  end

  test "l'équipe d'une visite apparaît à côté du pseudo, même après un changement" do
    visit = counted_visit(users(:alice), restaurants(:nouveau))
    users(:alice).update_columns(team: "love")
    [ visit_path(visit), restaurant_path(restaurants(:nouveau)) ].each do |path|
      get path
      assert_select "#visit_#{visit.id}", text: /Par alice \(équipe Stop Speculoos\)/
    end
    get visit_path(visits(:petit_cafe_alice))
    assert_select "#visit_#{visits(:petit_cafe_alice).id}", text: /Par alice, le/
  end
end
