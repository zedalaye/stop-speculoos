require_relative "redaction"
require_relative "scrub"
require_relative "logs"
require_relative "middleware"

module ErrorTracking
  DEFAULT_TRACES_SAMPLE_RATE = 0.2

  # sentry-rails enregistre les requêtes SQL, les vues et le cache même quand la requête n'est
  # pas retenue, puis les jette : autant de temps perdu sur la plupart des pages.
  module SpansOnlyWhenSampled
    def get_current_transaction
      transaction = super
      transaction if transaction&.sampled
    end
  end

  class << self
    # Commit déployé : Hatchbox l'écrit dans le fichier REVISION.
    def revision(file = Rails.root.join("REVISION"))
      File.read(file).strip.presence if File.file?(file)
    end

    # Part des requêtes et des jobs mesurés, entre 0 et 1.
    def traces_sample_rate(value = ENV["SENTRY_TRACES_SAMPLE_RATE"])
      rate = Float(value.to_s, exception: false)
      rate&.between?(0, 1) ? rate : DEFAULT_TRACES_SAMPLE_RATE
    end

    def logs?(value = ENV["SENTRY_LOGS"])
      value.to_s.strip != "0"
    end

    # La sonde et les fichiers ne sont pas mesurés ; la décision d'un client ne compte pas.
    def sample(context, rate)
      path = context[:env] && context[:env]["PATH_INFO"].to_s
      path && (path == "/up" || path.start_with?("/assets/")) ? 0.0 : rate
    end

    # Les pannes de Solid Queue hors d'un job (base injoignable…) ne passent que par
    # on_thread_error. L'erreur d'un job y repasse aussi : le SDK ne l'envoie pas deux fois.
    #
    # L'abonné à Rails.error du SDK (register_error_subscriber) le ferait aussi, mais il
    # enverrait deux fois une erreur levée dans une vue : Rails lui signale en plus sa cause.
    def report_queue_failures
      previous = SolidQueue.on_thread_error
      SolidQueue.on_thread_error = lambda do |error|
        previous&.call(error)
        Sentry.capture_exception(error)
      end
    end

    def start
      rate = traces_sample_rate
      Sentry.init do |config|
        config.environment = Rails.env.to_s
        # Dès maintenant : le décompte des sessions garde la version lue au démarrage.
        config.release = revision
        config.server_name = nil
        config.send_default_pii = false
        config.data_collection.user_info = false
        config.data_collection.cookies = false
        config.data_collection.url_query_params = false
        config.data_collection.http_bodies = []
        config.data_collection.database_query_data = false
        config.data_collection.queues = false # arguments des jobs
        config.include_local_variables = false

        config.traces_sampler = ->(context) { sample(context, rate) } if rate.positive?
        config.profiles_sample_rate = nil
        # Santé des versions : un décompte des requêtes réussies ou en erreur, sans identifiant.
        config.auto_session_tracking = true
        config.send_client_reports = false
        config.send_modules = false
        config.spotlight = false

        # Ni fil d'Ariane, ni en-têtes de suivi ajoutés aux requêtes sortantes et aux jobs.
        config.breadcrumbs_logger = []
        config.before_breadcrumb = ->(*) { }
        config.enabled_patches = [ :puma ]
        config.propagate_traces = false
        config.trace_propagation_targets = []
        config.rails.active_job_propagate_traces = false
        config.skip_rake_integration = true # les arguments d'une tâche peuvent citer une adresse

        # Une erreur de job part quand ses essais sont épuisés, pas à chaque essai.
        config.rails.active_job_report_on_retry_error = false
        # Envoi en arrière-plan : un suivi lent ou injoignable ne retarde rien ; au-delà de la
        # file d'attente, les envois sont abandonnés.
        config.background_worker_threads = 1
        config.background_worker_max_queue = 100
        config.transport.open_timeout = 1
        config.transport.timeout = 2

        config.before_send = Scrub.method(:event)
        config.before_send_transaction = Scrub.method(:transaction)
        config.before_send_log = Scrub.method(:log)
      end
      # Sans fichier REVISION, pas de version devinée (git, variables d'autres hébergeurs).
      Sentry.configuration.release = revision

      Sentry::Rails::Tracing.singleton_class.prepend(SpansOnlyWhenSampled)
      Rails.application.config.middleware.insert_before Sentry::Rails::CaptureExceptions, IgnoreClientTrace
      Rails.application.config.middleware.insert_after Sentry::Rails::CaptureExceptions, NoSessionForHealthCheck
      Rails.application.config.after_initialize do
        report_queue_failures
        Logs.start if logs?
      end
    end
  end
end
