require "test_helper"
require "puma/configuration"

class RequestSizeTest < ActiveSupport::TestCase
  test "Puma refuse les requêtes plus lourdes que cinq photos" do
    configuration = Puma::Configuration.new(config_files: [ Rails.root.join("config/puma.rb").to_s ])
    configuration.clamp
    limit = configuration.options[:http_content_length_limit]
    assert_operator limit, :>=, Visit::MAX_PHOTOS * Visit::PhotoFile::MAX_BYTES + 1.megabyte
    assert_operator limit, :<=, 32.megabytes
  end
end
