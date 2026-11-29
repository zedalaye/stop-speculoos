require "test_helper"

# Les routes des engines de Rails ne vérifient ni la connexion ni la modération.
class FrameworkRoutesTest < ActionDispatch::IntegrationTest
  test "aucune route d'Active Storage, d'Action Mailbox ni d'Action Text" do
    paths = Rails.application.routes.routes.map { |route| route.path.spec.to_s }
    assert_empty paths.grep(%r{\A/rails/})
  end

  # Les routes internes des engines ne sont pas dans « bin/rails routes ».
  test "aucune route interne, et rien sur /cable" do
    routes = Rails.application.routes.routes
    assert_empty routes.select(&:internal).map { |route| route.path.spec.to_s }
    assert_empty routes.map { |route| route.path.spec.to_s }.grep(/cable/)

    get "/cable"
    assert_response :not_found
    get "/cable", headers: { "Connection" => "Upgrade", "Upgrade" => "websocket" }
    assert_response :not_found
  end

  test "l'envoi direct de fichier n'existe pas, connecté ou non" do
    assert_no_direct_upload
    sign_in_as users(:alice)
    assert_no_direct_upload
  end

  test "les fichiers stockés ne sont servis par aucune adresse d'Active Storage" do
    blob = ActiveStorage::Blob.create_and_upload!(io: file_fixture("cafe.png").open, filename: "cafe.png")
    variation = ActiveStorage::Variation.encode(resize_to_limit: [ 10, 10 ])
    key = ActiveStorage.verifier.generate({ key: blob.key, service_name: blob.service_name, content_type: "image/png", disposition: "inline" },
      purpose: :blob_key)

    [
      "blobs/#{blob.signed_id}/cafe.png",
      "blobs/redirect/#{blob.signed_id}/cafe.png",
      "blobs/proxy/#{blob.signed_id}/cafe.png",
      "representations/#{blob.signed_id}/#{variation}/cafe.png",
      "representations/redirect/#{blob.signed_id}/#{variation}/cafe.png",
      "representations/proxy/#{blob.signed_id}/#{variation}/cafe.png",
      "disk/#{key}/cafe.png"
    ].each do |path|
      get "/rails/active_storage/#{path}"
      assert_response :not_found, path
    end
  ensure
    blob&.purge
  end

  private

  def assert_no_direct_upload
    assert_no_difference -> { ActiveStorage::Blob.count } do
      post "/rails/active_storage/direct_uploads",
        params: { blob: { filename: "a.png", byte_size: 1, checksum: "x", content_type: "image/png" } }, as: :json
    end
    assert_response :not_found
  end
end
