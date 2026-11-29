require "test_helper"

class Admin::PhotosControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    require_vips
    @visit = visits(:petit_cafe_alice)
    @photo, @other = add_photos(@visit, 2)
    PhotoReport.report(@photo, users(:bob))
  end

  test "réservé aux admins, même pour l'auteur de la photo" do
    assert_no_difference [ "PhotoReport.count", "ActiveStorage::Attachment.count" ] do
      try_everything { assert_redirected_to sign_in_path }
      sign_in_as users(:alice)
      try_everything { assert_response :not_found }
    end
  end

  test "liste des photos signalées" do
    sign_in_as users(:diane)
    get admin_photos_path
    assert_select "#pending-count", "1 photo signalée"
    assert_select "#photo_#{@photo.id} img[src=?]", visit_photo_path(@visit, @photo, :thumb)
    assert_select "#photo_#{@photo.id}", text: /Signalée par bob/
    assert_select "#photo_#{@other.id}", count: 0

    get admin_visits_path
    assert_select "#moderation-tabs a[href=?]", admin_photos_path, text: "Photos signalées (1)"
    get admin_photos_path, headers: { "Accept-Language" => "en" }
    assert_select "h1", "Reported photos"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "retirer une photo : effet immédiat, fichiers supprimés, visite toujours publiée" do
    sign_in_as users(:diane)
    seen = @visit.reload.review_version
    perform_enqueued_jobs { delete admin_photo_path(@photo), headers: { "Referer" => visit_url(@visit) } }
    assert_redirected_to visit_path(@visit)
    assert_equal "Photo retirée.", flash[:notice]

    assert_equal [ @other ], @visit.reload.ordered_photos
    assert_equal :approved, @visit.status
    assert_not_equal seen, @visit.review_version
    assert_not stored?(@photo.blob)
    assert_not PhotoReport.exists?
    get visit_photo_path(@visit, @photo, :thumb)
    assert_response :not_found
  end

  test "retirer une photo jamais signalée" do
    sign_in_as users(:diane)
    delete admin_photo_path(@other)
    assert_redirected_to admin_photos_path
    assert_equal [ @photo ], @visit.reload.ordered_photos
  end

  test "garder une photo signalée" do
    sign_in_as users(:diane)
    patch keep_admin_photo_path(@photo)
    assert_redirected_to admin_photos_path
    assert_not PhotoReport.exists?
    assert_equal 2, @visit.reload.photos.count
  end

  test "photo gardée ou retirée : inscrit au journal, une fois" do
    sign_in_as users(:diane)
    2.times { patch keep_admin_photo_path(@photo) } # la seconde fois, plus rien à décider
    2.times { delete admin_photo_path(@photo) }
    assert_response :not_found
    assert_equal [ [ "keep_photo", @visit, users(:diane) ], [ "remove_photo", @visit, users(:diane) ] ],
      ModerationAction.order(:id).map { |line| [ line.action, line.subject, line.admin ] }
  end

  test "sans journal, ni photo gardée ni photo retirée" do
    sign_in_as users(:diane)
    assert_no_difference [ "PhotoReport.count", "ActiveStorage::Attachment.count" ] do
      with_failing_journal { patch keep_admin_photo_path(@photo) }
      with_failing_journal { delete admin_photo_path(@photo) }
    end
  end

  test "seules les photos de visites sont concernées" do
    variant = @photo.blob.variant_records.first.image.attachment
    sign_in_as users(:diane)
    [ variant.id, 0 ].each do |id|
      delete admin_photo_path(id)
      assert_response :not_found
    end
    assert ActiveStorage::Attachment.exists?(variant.id)
  end

  test "le signalement disparaît avec la photo, la visite ou le compte de l'auteur" do
    PhotoReport.report(@other, users(:bob))
    assert_difference("PhotoReport.count", -1) { @visit.revise({}, removed_photo_ids: [ @photo.id ]) }
    assert_difference("PhotoReport.count", -1) { users(:alice).destroy! }
  end

  test "supprimer le compte qui a signalé garde le signalement" do
    assert_no_difference("PhotoReport.count") { users(:bob).destroy! }
    assert_nil PhotoReport.sole.user
  end

  private

  def try_everything
    [ -> { get admin_photos_path }, -> { delete admin_photo_path(@photo) }, -> { patch keep_admin_photo_path(@photo) } ].each do |request|
      request.call
      yield
    end
  end
end
