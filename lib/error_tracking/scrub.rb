# Listes des champs autorisés à partir : ce qu'une nouvelle version du SDK, ou notre code,
# ajouterait ne part pas de lui-même. En cas d'erreur ici, le SDK jette l'envoi.
module ErrorTracking
  module Scrub
    TAGS = %w[queue].freeze
    JOB_CONTEXT = %w[job_class job_id queue provider_job_id].freeze
    TRACE_CONTEXT = %i[trace_id span_id parent_span_id op status origin].freeze
    TRACE_DATA = %w[http.response.status_code http.server.request.time_in_queue messaging.destination.name
      messaging.message.retry.count messaging.message.receive.latency].freeze
    SPAN = %i[trace_id span_id parent_span_id start_timestamp timestamp op status origin].freeze
    # Par type d'opération : les données de span autorisées (jamais les clés de cache ni
    # celles des fichiers, qui peuvent contenir une IP, un e-mail ou un compte).
    SPAN_DATA = {
      "db.sql.active_record" => %w[db.system code.filepath code.lineno code.function],
      "template.render_template.action_view" => [],
      "view.process_action.action_controller" => %w[method],
      "cache.get" => %w[cache.hit], "cache.put" => [], "cache.remove" => [], "cache.flush" => [],
      "queue.publish" => %w[messaging.destination.name],
      "file.service_upload.active_storage" => [], "file.service_download.active_storage" => [],
      "file.service_streaming_download.active_storage" => [], "file.service_download_chunk.active_storage" => [],
      "file.service_delete.active_storage" => [], "file.service_delete_prefixed.active_storage" => [],
      "file.service_exist.active_storage" => [], "file.service_url.active_storage" => []
    }.freeze
    LOG_ATTRIBUTES = %w[controller action method status duration_ms job_class queue executions outcome
      sentry.environment sentry.release sentry.sdk.name sentry.sdk.version sentry.origin].freeze

    class << self
      def event(event, _hint = nil)
        event.exception&.values&.each { |exception| exception.value = exception_message(exception) }
        event.message = event.message.present? ? Redaction.message(event.message) : ""
        common(event)
        # Hors d'un contrôleur ou d'un job, le nom est le chemin demandé, écrit par le client.
        event.transaction = nil if event.transaction_info&.dig(:source) == :url
        event
      end

      def transaction(event, _hint = nil)
        # Sans contrôleur ni job (route inconnue, redirection), pas de nom sûr : rien ne part.
        return if event.transaction_info&.dig(:source) == :url

        common(event)
        event.spans = event.spans.filter_map { |span| safe_span(span) }
        event.measurements = {}
        event.profile = nil
        event
      end

      def log(log)
        log.body = Redaction.message(log.body)
        log.attributes = log.attributes.select { |name, _| LOG_ATTRIBUTES.include?(name.to_s) }
        log
      end

      private

      # Sans la classe, que le SDK ajoute à la fin de la première ligne et qu'il envoie à part.
      def exception_message(exception)
        Redaction.message(exception.value.to_s.lines.first.to_s.chomp.delete_suffix(" (#{exception.type})"))
      end

      def common(event)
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
        request(event.request) if event.request
      end

      def safe_contexts(contexts)
        safe = contexts.slice(:runtime)
        job = contexts[:active_job]
        safe[:active_job] = job.select { |name, _| JOB_CONTEXT.include?(name.to_s) } if job
        if (trace = contexts[:trace])
          safe[:trace] = trace.slice(*TRACE_CONTEXT)
          data = trace[:data].to_h.slice(*TRACE_DATA)
          safe[:trace][:data] = data if data.any?
        end
        safe
      end

      # La méthode et le chemin : ni paramètres, ni corps, ni cookies, ni en-têtes, ni IP.
      def request(request)
        path = request.url && Redaction.path(request.url.sub(%r{\A[a-z]+://[^/]*}i, ""))
        (request.instance_variables - [ :@method ]).each { |name| request.remove_instance_variable(name) }
        request.url = path if path.present?
      end

      def safe_span(span)
        allowed = SPAN_DATA[span[:op]]
        return unless allowed

        safe = span.slice(*SPAN)
        safe[:data] = span[:data].to_h.transform_keys(&:to_s).slice(*allowed)
        description = safe_description(span[:op], span[:description])
        safe[:description] = description if description
        safe
      end

      def safe_description(op, description)
        case op
        when "db.sql.active_record" then Redaction.sql(description)
        when "template.render_template.action_view" then description.to_s.delete_prefix("#{Rails.root}/").then { |path| path.start_with?("/") ? File.basename(path) : path }
        # Nom de classe (contrôleur#action, job, stockage ou cache).
        else description.to_s[/\A[\w:#]+\z/]
        end
      end
    end
  end
end
