require "test_helper"
require "active_storage/service/s3_service"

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

  test "stockage injoignable ou en panne : 503, jamais gardée en cache" do
    [ Seahorse::Client::NetworkingError.new(Errno::ECONNREFUSED.new), s3_error(503), s3_error(500) ].each do |error|
      with_method(ActiveStorage::Service::DiskService, :download, ->(*) { raise error }) do
        get visit_photo_path(@visit, @photo, :thumb)
      end
      assert_unavailable
    end

    get visit_photo_path(@visit, @photo, :thumb)
    assert_response :success
    assert_cache "max-age=300", "public"
  end

  test "stockage en panne pendant qu'une variante est refaite : 503" do
    @photo.blob.variant_records.destroy_all
    error = Seahorse::Client::NetworkingError.new(Net::ReadTimeout.new)
    with_method(ActiveStorage::Service::DiskService, :download, ->(*, &) { raise error }) do
      get visit_photo_path(@visit, @photo, :thumb)
    end
    assert_unavailable
  end

  test "accès refusé par S3 : une erreur à corriger, pas une panne passagère" do
    error = s3_error(403)
    with_method(ActiveStorage::Service::DiskService, :download, ->(*) { raise error }) do
      assert_raises(Aws::S3::Errors::ServiceError) { get visit_photo_path(@visit, @photo, :thumb) }
    end
  end

  # Un serveur local accepte les connexions sans jamais répondre.
  test "S3 muet : l'affichage abandonne vite, après un seul essai" do
    server = TCPServer.new("127.0.0.1", 0)
    connections = []
    accepting = Thread.new { loop { connections << server.accept } }

    with_display_service("endpoint" => "http://127.0.0.1:#{server.addr[1]}") do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      get visit_photo_path(@visit, @photo, :thumb)
      assert_unavailable
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 8
      assert_equal 1, connections.size
    end
  ensure
    accepting&.kill
    [ *connections, server ].compact.each(&:close)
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

  test "10 000 photos en six heures et par réseau, un /48 en IPv6" do
    site = ->(number) { { "REMOTE_ADDR" => "2001:db8:1:#{number}::1" } }
    with_rate_limit_store(step: 500) do
      freeze_time do
        20.times do |number|
          get visit_photo_path(@visit, @photo, :thumb), headers: site.(number)
          assert_response :success
        end
        get visit_photo_path(@visit, @photo, :thumb), headers: site.(20)
        assert_response :too_many_requests
        get visit_photo_path(@visit, @photo, :thumb), headers: { "REMOTE_ADDR" => "2001:db8:2::1" }
        assert_response :success
      end

      travel 5.hours + 59.minutes do
        get visit_photo_path(@visit, @photo, :thumb), headers: site.(20)
        assert_response :too_many_requests
      end
      travel 6.hours + 1.minute do
        get visit_photo_path(@visit, @photo, :thumb), headers: site.(20)
        assert_response :success
      end
    end
  end

  test "une adresse IPv4 qui reste sous la limite par minute atteint celle de six heures" do
    with_rate_limit_store(step: 500) do
      20.times do |minute|
        travel minute.minutes + minute.seconds do
          get visit_photo_path(@visit, @photo, :thumb)
          assert_response :success
        end
      end
      travel 30.minutes do
        get visit_photo_path(@visit, @photo, :thumb)
        assert_response :too_many_requests
      end
    end
  end

  private

  def assert_unavailable
    assert_response :service_unavailable
    assert_empty response.body
    assert_cache "no-store"
    assert_nil response.headers["ETag"]
  end

  def s3_error(status)
    context = Seahorse::Client::RequestContext.new
    context.http_response.status_code = status
    Aws::S3::Errors::ServiceError.new(context, "erreur S3")
  end

  # Le service d'affichage de la production (config/storage.yml), avec une clé factice.
  def with_display_service(options)
    services = ActiveStorage::Blob.services
    configurations = Rails.configuration.active_storage.service_configurations
    display = configurations.fetch("amazon_display").merge(
      "service" => "S3", "bucket" => "bucket-factice", "region" => "eu-north-1", "access_key_id" => "cle-factice", "secret_access_key" => "secret-factice"
    )
    ActiveStorage::Blob.services = ActiveStorage::Service::Registry.new(configurations.merge("test_display" => display.merge(options)))
    yield
  ensure
    ActiveStorage::Blob.services = services
  end

  def assert_cache(*directives)
    assert_equal directives.sort, response.headers["Cache-Control"].split(", ").sort
  end
end
