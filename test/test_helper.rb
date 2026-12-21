ENV["RAILS_ENV"] ||= "test"
# Les tests n'envoient jamais d'erreurs à un vrai suivi, même si la variable est exportée.
ENV.delete("SENTRY_DSN")
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Lance les tests en parallèle (une base PostgreSQL par processus).
    parallelize(workers: :number_of_processors)

    # Charge toutes les fixtures de test/fixtures/*.yml, dans l'ordre alphabétique.
    fixtures :all
  end
end

# Mot de passe commun à tous les comptes activés des fixtures (test/fixtures/users.yml).
FIXTURE_PASSWORD = "cafe-sans-speculoos".freeze

module SignInHelper
  # Compte connecté d'après le cookie de session, ou nil.
  def signed_in_user
    UserSession.resume(session[:user_session])&.user
  end

  def sign_in_as(user, password: FIXTURE_PASSWORD)
    post sign_in_path, params: { email: user.email, password: password }
    assert_equal user, signed_in_user, "la connexion de #{user.username} a échoué"
  end

  def count_password_hashes
    count = 0
    engine = BCrypt::Engine.singleton_class
    original = BCrypt::Engine.method(:hash_secret)
    engine.define_method(:hash_secret) { |*args| count += 1; original.call(*args) }
    yield
    count
  ensure
    engine.define_method(:hash_secret, original)
  end
end

module RateLimitHelper
  # L'environnement de test n'a pas de cache : on compte dans un cache en mémoire. Chaque
  # requête compte pour step, pour atteindre vite les grandes limites.
  def with_rate_limit_store(step: 1)
    memory = ActiveSupport::Cache::MemoryStore.new
    store = ApplicationController.cache_store
    store.define_singleton_method(:increment) { |key, amount, **options| memory.increment(key, amount * step, **options) }
    store.define_singleton_method(:delete) { |key, *| memory.delete(key) }
    yield
  ensure
    store.singleton_class.remove_method(:increment, :delete)
  end
end

module EnvHelper
  # Variables d'environnement, le temps du bloc.
  def with_env(variables)
    before = variables.to_h { |name, _| [ name, ENV[name] ] }
    ENV.update(variables)
    yield
  ensure
    ENV.update(before)
  end
end

class ActionDispatch::IntegrationTest
  include RateLimitHelper
  include SignInHelper
end

# Photos de test. Sans libvips, les tests concernés sont passés ; en CI ils échouent.
module PhotoHelper
  def require_vips
    return if Visit::PhotoFile.vips_available?

    flunk "libvips est indispensable en CI" if ENV["CI"]
    skip "libvips n'est pas installée"
  end

  def without_vips
    with_method(Visit::PhotoFile.singleton_class, :vips_available?, -> { false }) { yield }
  end

  # Remplace une méthode le temps du bloc.
  def with_method(owner, name, replacement)
    original = owner.instance_method(name)
    owner.define_method(name, replacement)
    yield
  ensure
    owner.define_method(name, original)
  end

  def image(width = 20, height = 10)
    Vips::Image.black(width, height, bands: 3)
  end

  # Photo de 60 × 30 à tourner de 90°, avec tout ce qu'un téléphone peut y mettre :
  # position GPS, appareil, XMP, IPTC, profil de couleurs, et des octets après la fin.
  def phone_jpeg
    tagged = image(60, 30).mutate do |i|
      i.set_type!(GObject::GINT_TYPE, "orientation", 6)
      i.set_type!(GObject::GSTR_TYPE, "exif-ifd0-Model", "Telephone secret")
      i.set_type!(GObject::GSTR_TYPE, "exif-ifd3-GPSLatitude", "45/1 45/1 0/1")
      i.set_type!(GObject::GSTR_TYPE, "exif-ifd3-GPSLatitudeRef", "N")
      i.set_type!(Vips::BLOB_TYPE, "xmp-data", "<x:xmpmeta>XMP secret</x:xmpmeta>")
      i.set_type!(Vips::BLOB_TYPE, "iptc-data", "Photoshop 3.0\0IPTC secret")
    end
    tagged.jpegsave_buffer(profile: "p3") + "octets secrets"
  end

  # Une image différente à chaque fois, pour les tests qui en envoient plusieurs.
  def different_image
    @different_images = @different_images.to_i + 1
    Vips::Image.gaussnoise(20, 10, seed: @different_images).cast(:uchar).write_to_buffer(".png")
  end

  def upload(bytes = different_image, name = "photo.png", type = "image/png")
    file = Tempfile.new([ "photo", File.extname(name) ], binmode: true)
    file.write(bytes)
    file.rewind
    Rack::Test::UploadedFile.new(file.path, type, true, original_filename: name).tap { |uploaded| uploaded.instance_variable_set(:@kept, file) }
  end

  # Ajoute directement des photos à une visite, sans changer son état.
  def add_photos(visit, count = 1)
    batch = Visit::PhotoBatch.new(Array.new(count) { upload })
    assert_nil batch.store
    visit.photos.attach(batch.blobs)
    assert visit.errors.none?, visit.errors.full_messages.to_sentence
    visit.photos_attachments.order(:id).last(count)
  end

  # Photo sans fichier, pour les tests qui ne la lisent pas : libvips est inutile.
  def add_photo_record(visit, checksum: SecureRandom.base64)
    blob = ActiveStorage::Blob.create!(key: SecureRandom.hex, filename: "photo.webp", content_type: "image/webp", byte_size: 1, checksum: checksum,
      service_name: ActiveStorage::Blob.service.name, metadata: { Visit::PhotoBatch::MARK => true, identified: true, analyzed: true, width: 20, height: 10 })
    ActiveStorage::Attachment.insert!({ name: "photos", record_type: "Visit", record_id: visit.id, blob_id: blob.id })
    visit.reload.ordered_photos.last
  end

  def stored?(blob)
    blob.service.exist?(blob.key)
  end
end

module VisitHelper
  # Attributs d'une nouvelle visite, avec trois réponses (le bonus des réponses), sans photo.
  def rated(**attributes)
    { accompaniment: "nothing", enthusiasm: 2, welcome: 1, ending: 0 }.merge(attributes)
  end

  # Compte activé de plus, dans une équipe.
  def member(team, name)
    User.create!(email: "#{name}@example.com", username: name, password: FIXTURE_PASSWORD, activated_at: Time.current, team: team)
  end

  # Visite avec un restaurant nouveau, comme depuis le formulaire : à envoyer par submit.
  def visit_with_new_restaurant(user, **restaurant)
    restaurant = user.restaurants.new(name: "Encore un", address: "6 rue des Arts, 31000 Toulouse", latitude: 43.6, longitude: 1.4, **restaurant)
    Visit.new(user: user, restaurant: restaurant, **rated)
  end

  # Visite validée qui compte, avec une photo.
  def counted_visit(user, restaurant, **attributes)
    Visit.create!(user: user, restaurant: restaurant, moderated: true, **rated(**attributes)).tap { |visit| add_photo_record(visit) }
  end

  # Visite sans compte validée, avec une photo.
  def guest_visit(team, restaurant, **attributes)
    Visit.create!(team: team, restaurant: restaurant, rights_waived: true, moderated: true, accompaniment: "nothing", **attributes).tap { |visit| add_photo_record(visit) }
  end
end

module JournalHelper
  # Le journal ne peut pas être écrit, le temps du bloc.
  def with_failing_journal
    original = ModerationAction.method(:record!)
    ModerationAction.define_singleton_method(:record!) { |*, **| raise ActiveRecord::StatementInvalid, "panne" }
    yield
  rescue ActiveRecord::StatementInvalid
    # selon l'appelant ; seul compte l'état de la base
  ensure
    ModerationAction.define_singleton_method(:record!, original)
  end
end

class ActiveSupport::TestCase
  include PhotoHelper, VisitHelper, EnvHelper, JournalHelper
end
