require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Photos sur S3 (config/storage.yml). S'il manque une variable, le reste de l'application
  # fonctionne et seules les photos échouent, avec un message qui la nomme.
  config.active_storage.service = :amazon

  # Hatchbox (Caddy) termine le TLS et redirige déjà HTTP vers HTTPS : tout ce qui arrive
  # ici est traité comme du HTTPS, avec HSTS et des cookies « secure ». HSTS sans les
  # sous-domaines : ceux du domaine n'appartiennent pas forcément à l'application.
  config.assume_ssl = true
  config.force_ssl = true
  config.ssl_options = {
    redirect: { exclude: ->(request) { request.path == "/up" } },
    hsts: { subdomains: false }
  }
  config.session_store :cookie_store, key: "_stop_speculoos_session", secure: true

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Cache en base, partagé entre processus : les limitations de débit en dépendent.
  config.cache_store = :solid_cache_store

  # Replace the default in-process and non-durable queuing backend for Active Job.
  config.active_job.queue_adapter = :solid_queue

  # E-mails envoyés par le SMTP de Resend (https://resend.com/docs/send-with-rails-smtp).
  # Variables à définir dans Hatchbox : RESEND_API_KEY, MAILER_FROM et APP_HOST.
  # Lues ici sans ENV.fetch pour ne pas bloquer assets:precompile ; s'il en
  # manque une, ApplicationMailer refuse d'envoyer avec un message explicite.
  config.action_mailer.raise_delivery_errors = true
  config.action_mailer.perform_deliveries = true
  # En debug, Action Mailer écrit tout l'e-mail dans les logs, lien d'activation compris.
  config.action_mailer.logger = ActiveSupport::TaggedLogging.logger(STDOUT, level: :info)
  config.action_mailer.delivery_method = :smtp

  # Hôte des liens dans les e-mails (activation, mot de passe oublié).
  config.action_mailer.default_url_options = { host: ENV["APP_HOST"], protocol: "https" }

  config.action_mailer.smtp_settings = {
    address:        "smtp.resend.com",
    port:           465,
    tls:            true,
    domain:         ENV["APP_HOST"],
    user_name:      "resend",
    password:       ENV["RESEND_API_KEY"],
    authentication: :plain
  }

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Seul APP_HOST est servi (protection contre les en-têtes Host falsifiés). Sans lui,
  # tout est refusé sauf /up, la sonde, appelée sans nom de domaine.
  config.hosts = [ ENV["APP_HOST"].to_s.strip.presence || "app-host-manquant.invalid" ]
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
