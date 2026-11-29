require "test_helper"

class PhotoReportsControllerTest < ActionDispatch::IntegrationTest
  setup do
    require_vips
    @visit = visits(:petit_cafe_alice)
    @photo = add_photos(@visit).sole
  end

  test "signaler une photo publiée, sans compte ou connecté : une seule fois par photo" do
    assert_difference "PhotoReport.count" do
      post visit_photo_report_path(@visit, @photo)
    end
    assert_redirected_to visit_path(@visit)
    assert_equal "Merci, l'équipe va revoir cette photo.", flash[:notice]
    assert_nil PhotoReport.sole.user

    sign_in_as users(:bob)
    assert_no_difference "PhotoReport.count" do
      post visit_photo_report_path(@visit, @photo)
    end
    assert_redirected_to visit_path(@visit)

    PhotoReport.delete_all
    post visit_photo_report_path(@visit, @photo)
    assert_equal users(:bob), PhotoReport.sole.user
    get visit_photo_path(@visit, @photo, :thumb)
    assert_response :success, "la photo reste visible jusqu'à la décision d'un admin"
  end

  test "on ne signale qu'une photo qu'on peut voir" do
    @visit.update!(moderated: false)
    assert_no_difference "PhotoReport.count" do
      post visit_photo_report_path(@visit, @photo)
      assert_response :not_found
      post visit_photo_report_path(visits(:petit_cafe_bob), @photo)
      assert_response :not_found
    end
  end

  test "le bouton est sur la page de la visite, pas pour l'auteur ni les admins" do
    report = [ "form[action=?]", visit_photo_report_path(@visit, @photo) ]
    remove = [ "form[action=?] input[name=_method][value=delete]", admin_photo_path(@photo) ]

    get visit_path(@visit)
    assert_select(*report)
    assert_select(*remove, count: 0)

    sign_in_as users(:alice)
    get visit_path(@visit)
    assert_select(*report, count: 0)
    assert_select(*remove, count: 0)
    delete sign_out_path

    sign_in_as users(:diane)
    get visit_path(@visit)
    assert_select(*report, count: 0)
    assert_select(*remove)
  end

  test "10 signalements par heure et par réseau" do
    with_rate_limit_store do
      freeze_time do
        10.times { post visit_photo_report_path(@visit, @photo) }
        assert_redirected_to visit_path(@visit)
        post visit_photo_report_path(@visit, @photo)
        assert_response :too_many_requests
      end
    end
  end
end
