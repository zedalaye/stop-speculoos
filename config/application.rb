require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
# Sans usage ici, et leurs engines ajoutent des routes publiques :
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

require_relative "../lib/middleware/client_address_check"
require_relative "../lib/middleware/permissions_policy_header"

module StopSpeculoos
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks active_storage middleware error_tracking])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Aucune route Active Storage (envoi direct, disque, redirections, proxy,
    # variantes) : elles ne vérifient ni la connexion ni la modération. Les photos
    # passeront par un contrôleur de l'application qui vérifie Visit.visible_to.
    config.active_storage.draw_routes = false

    config.middleware.insert_after ActionDispatch::RemoteIp, ClientAddressCheck

    # Position pour le site seul, ni caméra ni micro, sur toutes les réponses.
    config.middleware.insert_before 0, PermissionsPolicyHeader

    # Action Cable n'est pas utilisé : pas de route non plus.
    config.action_cable.mount_path = nil

    # Variables nécessaires au stockage des photos sur S3 (config/storage.yml).
    config.x.photo_storage_env = %w[S3_BUCKET AWS_REGION AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY].freeze

    # i18n configuration
    config.i18n.available_locales = [ :en, :fr ]
    config.i18n.default_locale = :fr

    # Messages d'erreur en phrase entière, sans le nom du champ (clé format).
    config.active_model.i18n_customize_full_message = true

    # Don't generate system test files.
    config.generators.system_tests = nil
  end
end
