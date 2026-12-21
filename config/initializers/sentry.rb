# Erreurs du serveur envoyées à un suivi compatible Sentry, seulement si SENTRY_DSN est définie.
# Sans elle, rien n'est initialisé et rien n'est envoyé.
#
# Aucune donnée personnelle ne doit partir. Les réglages du SDK coupent la collecte, puis
# ErrorTracking.scrub ne garde de chaque événement que ce qui est listé ici : un champ
# ajouté par une nouvelle version du SDK, ou par notre code, ne part pas de lui-même.
# Rien pour le navigateur, ni traces, ni profils, ni journaux, ni sessions.
module ErrorTracking
  HIDDEN = "[message retiré]".freeze

  # Un message d'erreur peut citer une saisie, une adresse ou une requête SQL. Seuls passent
  # ceux qui ne nomment que du code.
  SAFE_MESSAGES = {
    "NameError" => /\Aundefined local variable or method '\w+[?!=]?' for (?:main|nil|an instance of [\w:]+)/,
    "NoMethodError" => /\Aundefined method '\w+[?!=]?' for (?:nil|true|false|an instance of [\w:]+|(?:class|module) [\w:]+)/,
    # Nom de la classe d'une erreur du serveur d'e-mail.
    "AccountEmailJob::DeliveryFailed" => /\ANet::\w+/
  }.freeze

  TAGS = %w[queue].freeze
  JOB_CONTEXT = %w[job_class job_id queue provider_job_id].freeze

  class << self
    # En cas d'erreur ici, le SDK jette l'événement : rien ne part sans être passé par là.
    def scrub(event, _hint = nil)
      event.exception&.values&.each { |exception| exception.value = safe_message(exception) }
      event.message = event.message.present? ? HIDDEN : ""
      event.user = {}
      event.extra = {}
      event.breadcrumbs = nil
      event.modules = nil
      event.server_name = nil
      event.attachments = []
      event.tags = event.tags.select { |name, _| TAGS.include?(name.to_s) }
      event.contexts = safe_contexts(event.contexts)
      # Reprendrait des en-têtes « baggage » envoyés par le client.
      event.dynamic_sampling_context = nil
      # Hors d'un contrôleur ou d'un job, le nom est le chemin demandé, écrit par le client.
      event.transaction = nil if event.transaction_info&.dig(:source) == :url
      scrub_request(event.request) if event.request
      event
    end

    # Commit déployé : Hatchbox l'écrit dans le fichier REVISION.
    def revision(file = Rails.root.join("REVISION"))
      File.read(file).strip.presence if File.file?(file)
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
      Sentry.init do |config|
        config.environment = Rails.env.to_s
        config.send_default_pii = false
        config.data_collection.user_info = false
        config.data_collection.cookies = false
        config.data_collection.url_query_params = false
        config.data_collection.http_bodies = []
        config.data_collection.database_query_data = false
        config.data_collection.queues = false # arguments des jobs
        config.include_local_variables = false

        config.traces_sample_rate = nil
        config.profiles_sample_rate = nil
        config.auto_session_tracking = false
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
        # file d'attente, les événements sont abandonnés.
        config.background_worker_threads = 1
        config.background_worker_max_queue = 30
        config.transport.open_timeout = 1
        config.transport.timeout = 2

        config.before_send = method(:scrub)
      end
      # Après init, qui sinon devinerait une version (git, variables d'autres hébergeurs).
      Sentry.configuration.release = revision
    end

    private

    def safe_message(exception)
      pattern = SAFE_MESSAGES[exception.type]
      (pattern && exception.value.to_s[pattern]) || HIDDEN
    end

    def safe_contexts(contexts)
      safe = contexts.slice(:runtime)
      job = contexts[:active_job]
      safe[:active_job] = job.select { |name, _| JOB_CONTEXT.include?(name.to_s) } if job
      safe
    end

    # La méthode seule : ni adresse, ni paramètres, ni corps, ni cookies, ni en-têtes, ni IP.
    def scrub_request(request)
      (request.instance_variables - [ :@method ]).each { |name| request.remove_instance_variable(name) }
    end
  end
end

if ENV["SENTRY_DSN"].present?
  begin
    ErrorTracking.start
    Rails.application.config.after_initialize { ErrorTracking.report_queue_failures }
  rescue StandardError => error
    # Sans le message, qui citerait l'adresse : l'application démarre sans suivi.
    Rails.logger.warn("[suivi] SENTRY_DSN inutilisable (#{error.class}) : erreurs non envoyées.")
  end
end
