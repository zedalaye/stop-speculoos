require "test_helper"

# Les réponses attendues par visit_upload_controller.js (VisitUploads).
class VisitUploadTest < ActionDispatch::IntegrationTest
  include PhotoHelper

  HEADERS = { "X-Visit-Upload" => "1" }.freeze

  setup do
    @restaurant = restaurants(:nouveau)
  end

  def submit(**attributes)
    post restaurant_visits_path(@restaurant), headers: HEADERS, params: { visit: { accompaniment: "nothing", **attributes } }
  end

  test "visite enregistrée : 201 et l'adresse de la suite, le message reste pour elle" do
    require_vips
    sign_in_as users(:alice)

    assert_difference -> { Visit.count }, 1 do
      submit new_photos: [ upload ]
    end

    assert_response :created
    assert_nil response.headers["Location"]
    assert_equal visit_url(Visit.last), response.headers["X-Upload-Location"]
    assert_empty response.body

    get response.headers["X-Upload-Location"]
    assert_select ".flash-notice"
  end

  test "formulaire refusé : la page, avec ses erreurs" do
    sign_in_as users(:alice)

    submit

    assert_response :unprocessable_entity
    assert_select "form[data-controller~=visit-upload]"
    assert_nil response.headers["X-Upload-Location"]
  end

  # Un filtre qui redirige ne laisse pas la redirection se faire suivre non plus.
  test "connexion demandée : 201 et l'adresse de la page de connexion" do
    post visits_path, headers: HEADERS, params: { visit: { accompaniment: "nothing" } }

    assert_response :created
    assert_equal sign_in_url, response.headers["X-Upload-Location"]
  end

  test "sans l'en-tête, la redirection habituelle" do
    post visits_path, params: { visit: { accompaniment: "nothing" } }

    assert_redirected_to sign_in_path
  end

  test "chaque formulaire de visite suit la progression et a ses messages" do
    sign_in_as users(:alice)

    [ new_restaurant_visit_path(@restaurant), edit_visit_path(users(:alice).visits.first), new_visit_path(q: "introuvable") ].each do |path|
      get path

      assert_select "form[data-controller~=visit-upload][data-visit-upload-failed-value=?]", "L'envoi a échoué, vérifie ta connexion et réessaie." do
        assert_select "[data-visit-upload-target=announce][role=status]"
        assert_select "[data-visit-upload-target=error][role=alert]"
        assert_select "progress[aria-label]"
      end
    end
  end
end
