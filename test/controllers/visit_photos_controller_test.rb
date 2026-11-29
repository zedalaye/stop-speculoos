require "test_helper"

class VisitPhotosControllerTest < ActionDispatch::IntegrationTest
  setup do
    require_vips
    @visit = visits(:petit_cafe_alice)
    @photo = add_photos(@visit).sole
  end

  test "photo d'une visite publiée : pour tous, en variante, cache public de cinq minutes" do
    %i[thumb medium].each do |variant|
      get visit_photo_path(@visit, @photo, variant)
      assert_response :success
      assert_equal "image/webp", response.media_type
      assert_equal @photo.variant(variant).download, response.body
      assert_cache "max-age=300", "public"
      assert_equal "nosniff", response.headers["X-Content-Type-Options"]
      assert_equal "same-origin", response.headers["Cross-Origin-Resource-Policy"]
      assert_match(/\Adefault-src 'none'; img-src 'self'; style-src-attr/, response.headers["Content-Security-Policy"])
      assert_match(/\Ainline/, response.headers["Content-Disposition"])
    end
  end

  test "photo d'une visite en attente ou refusée : auteur et admins seulement, jamais de cache partagé" do
    [ -> { @visit.update!(moderated: false) }, -> { @visit.reject! } ].each do |change|
      change.call
      get visit_photo_path(@visit, @photo, :thumb)
      assert_response :not_found
      sign_in_as users(:bob)
      get visit_photo_path(@visit, @photo, :thumb)
      assert_response :not_found
      delete sign_out_path

      [ users(:alice), users(:diane) ].each do |user|
        sign_in_as user
        get visit_photo_path(@visit, @photo, :thumb)
        assert_response :success
        assert_cache "max-age=0", "private", "must-revalidate"
        delete sign_out_path
      end
    end
  end

  test "photo d'une visite validée dont le restaurant ne l'est pas" do
    @visit.restaurant.reject!
    get visit_photo_path(@visit, @photo, :thumb)
    assert_response :not_found

    sign_in_as users(:alice)
    get visit_photo_path(@visit, @photo, :thumb)
    assert_cache "max-age=0", "private", "must-revalidate"
  end

  test "une photo déjà en cache ne coûte aucune lecture, mais l'accès est revérifié" do
    @visit.update!(moderated: false)
    sign_in_as users(:alice)
    get visit_photo_path(@visit, @photo, :thumb)
    etag = response.headers["ETag"]
    with_method(ActiveStorage::Service::DiskService, :download, ->(*) { raise "lecture inattendue" }) do
      get visit_photo_path(@visit, @photo, :thumb), headers: { "If-None-Match" => etag }
      assert_response :not_modified
      assert_cache "max-age=0", "private", "must-revalidate"
    end

    delete sign_out_path
    get visit_photo_path(@visit, @photo, :thumb), headers: { "If-None-Match" => etag }
    assert_response :not_found
  end

  test "aucun cookie, même connecté" do
    sign_in_as users(:alice)
    get visit_photo_path(@visit, @photo, :thumb)
    assert_nil response.headers["Set-Cookie"]
    get visits_path
    assert_response :success, "la connexion est gardée"
  end

  test "la photo doit appartenir à la visite de l'adresse" do
    hidden = visits(:petit_cafe_en_attente)
    hidden_photo = add_photos(hidden).sole
    get visit_photo_path(@visit, hidden_photo, :thumb)
    assert_response :not_found
    get visit_photo_path(@visit, 0, :thumb)
    assert_response :not_found
  end

  test "ni l'image complète ni une autre transformation" do
    %w[original large resize_to_limit thumbx].each do |variant|
      get "/visits/#{@visit.id}/photos/#{@photo.id}/#{variant}"
      assert_response :not_found
    end
    get "/visits/#{@visit.id}/photos/#{@photo.id}"
    assert_response :not_found
  end

  test "une variante est refaite si elle manque" do
    @photo.blob.variant_records.destroy_all
    get visit_photo_path(@visit, @photo, :thumb)
    assert_response :success
    assert_equal 1, @photo.blob.variant_records.count
  end

  test "fichier introuvable : 404" do
    @photo.blob.variant_records.each { |record| record.image.blob.delete }
    get visit_photo_path(@visit, @photo, :thumb)
    assert_response :not_found
  end

  test "600 photos par minute et par réseau" do
    with_rate_limit_store(step: 100) do
      freeze_time do
        6.times { get visit_photo_path(@visit, @photo, :thumb) }
        assert_response :success
        get visit_photo_path(@visit, @photo, :thumb)
        assert_response :too_many_requests
        get visit_photo_path(@visit, @photo, :thumb), headers: { "REMOTE_ADDR" => "198.51.100.7" }
        assert_response :success
      end
    end
  end

  private

  def assert_cache(*directives)
    assert_equal directives.sort, response.headers["Cache-Control"].split(", ").sort
  end
end
