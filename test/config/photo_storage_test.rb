require "test_helper"
require "open3"

# Stockage des photos de chaque environnement, dans un sous-processus. Aucune connexion à
# S3 : clés factices, et seule la configuration du client est lue.
class PhotoStorageTest < ActiveSupport::TestCase
  parallelize(workers: 1)

  SETTINGS = {
    "S3_BUCKET" => "bucket-factice", "AWS_REGION" => "eu-north-1",
    "AWS_ACCESS_KEY_ID" => "cle-factice", "AWS_SECRET_ACCESS_KEY" => "secret-factice"
  }.freeze

  SCRIPT = <<~RUBY.freeze
    Rails.application.eager_load!
    service = ActiveStorage::Blob.service
    result = { name: service.name, class: service.class.name, public: service.public? }
    if result[:class].end_with?("S3Service")
      config = service.client.client.config
      delays = ->(config) { [ config.http_open_timeout, config.http_read_timeout, config.retry_mode, config.max_attempts ] }
      display = ActiveStorage::Blob.services.fetch("\#{service.name}_display")
      result.update(
        bucket: service.bucket.name, region: config.region, delays: delays.(config),
        key: config.credentials.access_key_id, secret: config.credentials.secret_access_key, acl: service.upload_options[:acl],
        display: { bucket: display.bucket.name, delays: delays.(display.client.client.config) }
      )
    elsif result[:class].end_with?("UnconfiguredService")
      result[:errors] = {
        upload: [ "cle", StringIO.new ], download: [ "cle" ], download_chunk: [ "cle", 0..1 ],
        delete: [ "cle" ], delete_prefixed: [ "cle" ], exist?: [ "cle" ]
      }.map { |operation, arguments| service.public_send(operation, *arguments) rescue $!.message }
    end
    puts result.to_json
  RUBY

  test "production : S3 privé, entièrement réglé par l'environnement" do
    config = boot("production", SETTINGS)
    assert_equal "ActiveStorage::Service::S3Service", config["class"]
    assert_equal "amazon", config["name"]
    assert_not config["public"]
    assert_nil config["acl"]
    assert_equal SETTINGS.values, config.values_at("bucket", "region", "key", "secret")
    assert_equal [ 5, 10, "standard", 3 ], config["delays"]
  end

  test "production : l'affichage a le même bucket, avec des délais plus courts et un seul essai" do
    config = boot("production", SETTINGS)
    assert_equal({ "bucket" => "bucket-factice", "delays" => [ 2, 3, "standard", 1 ] }, config["display"])
  end

  test "production : s'il manque une variable, l'application démarre et l'erreur la nomme" do
    SETTINGS.each_key do |name|
      config = boot("production", SETTINGS.merge(name => ""))
      assert_equal "amazon", config["name"]
      assert_equal "ActiveStorage::Service::UnconfiguredService", config["class"]
      assert_equal 6, config["errors"].size
      config["errors"].each do |message|
        assert_match(/ : #{name} absente/, message)
        SETTINGS.except("AWS_REGION").each_value { |value| assert_not_includes message, value }
      end
    end
  end

  test "production : sans aucune variable, toutes sont nommées, au démarrage aussi" do
    config = boot("production")
    assert_includes config["errors"].first, SETTINGS.keys.join(", ")

    output, status = run_rails("production", "puts :ok", "SECRET_KEY_BASE_DUMMY" => nil, "SECRET_KEY_BASE" => "factice")
    assert status.success?, output
    assert_match(/\[photos\] Variables manquantes : #{SETTINGS.keys.join(', ')}/, output)
  end

  test "développement et test : disque local, même si S3 est réglé" do
    assert_equal "ActiveStorage::Service::DiskService", boot("development", SETTINGS)["class"]
    assert_equal :test, Rails.configuration.active_storage.service
  end

  private

  def boot(rails_env, env = {})
    output, status = run_rails(rails_env, SCRIPT, env)
    assert status.success?, "bin/rails runner (#{rails_env}) a échoué :\n#{output}"
    JSON.parse(output.lines.last)
  end

  def run_rails(rails_env, script, env)
    env = { "RAILS_ENV" => rails_env, "SECRET_KEY_BASE_DUMMY" => "1", "AWS_EC2_METADATA_DISABLED" => "true", "AWS_PROFILE" => nil }
      .merge(SETTINGS.transform_values { nil }, env)
    Open3.capture2e(env, Rails.root.join("bin/rails").to_s, "runner", script, chdir: Rails.root.to_s)
  end
end
