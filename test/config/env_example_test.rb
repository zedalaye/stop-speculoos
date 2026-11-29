require "test_helper"

# .env.example nomme toutes les variables que l'application lit, sans aucune valeur.
class EnvExampleTest < ActiveSupport::TestCase
  # Lues par l'application, mais pas à régler soi-même.
  INTERNAL = %w[BUNDLE_GEMFILE CI PIDFILE SECRET_KEY_BASE_DUMMY].freeze
  # Lues par Rails, Solid Queue ou libvips, pas par notre code.
  LIBRARIES = %w[DATABASE_URL RAILS_MASTER_KEY VIPS_CONCURRENCY].freeze

  test "toute variable lue par l'application y est, et réciproquement" do
    expected = read_by_application - INTERNAL + LIBRARIES
    assert_operator expected.size, :>, 10
    assert_equal expected.sort, documented.map(&:first).sort
  end

  test "des noms seulement, jamais de valeur" do
    assert_empty documented.select { |_name, value| value.present? }.map(&:first)
  end

  test "ce qui empêche de démarrer une fois vide est commenté" do
    active = Rails.root.join(".env.example").read.scan(/^([A-Z0-9_]+)=/).flatten
    assert_empty active & %w[JOB_CONCURRENCY PORT RAILS_LOG_LEVEL RAILS_MAX_THREADS WEB_CONCURRENCY]
  end

  private

  def documented
    Rails.root.join(".env.example").read.scan(/^(?:# )?([A-Z0-9_]+)=(.*)$/)
  end

  def read_by_application
    files = Rails.root.glob("{app,bin,config,db,lib}/**/*.{erb,rake,rb,ru,yml}") + Rails.root.glob("{bin/*,Rakefile,config.ru}")
    names = files.select(&:file?).flat_map do |file|
      file.read.scan(/ENV(?:\.(?:fetch|key\?|\[\])\(|\[)\s*["']([A-Z0-9_]+)/).flatten
    end
    (names + ApplicationMailer::DELIVERY_ENV + Rails.configuration.x.photo_storage_env).uniq
  end
end
