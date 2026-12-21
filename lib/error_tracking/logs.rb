# Une ligne par requête et par job, et nos avertissements. Les abonnés de sentry-rails ne sont
# pas utilisés : ils envoient les paramètres, le chemin et le SQL.
module ErrorTracking
  module Logs
    # Nos messages commencent par leur sujet entre crochets : « [photos] … ». Ceux de Rails et
    # des gems sont du texte libre (saisies, requêtes) et ne partent pas.
    OURS = /\A\[[\p{L}\-]+\] /

    class Warnings < ::Logger
      def initialize
        super(nil, level: ::Logger::WARN)
      end

      def add(severity, message = nil, progname = nil)
        return true if severity.to_i < ::Logger::WARN

        text = message || (block_given? ? yield : progname)
        Sentry.logger.public_send(severity >= ::Logger::ERROR ? :error : :warn, Redaction.message(text)) if OURS.match?(text.to_s)
        true
      end
    end

    class << self
      def start
        ActiveSupport::Notifications.subscribe("process_action.action_controller") { |event| request(event) }
        ActiveSupport::Notifications.subscribe("perform.active_job") { |event| job(event) }
        Rails.logger.broadcast_to(Warnings.new)
      end

      private

      def request(event)
        payload = event.payload
        return if payload[:controller] == "Rails::HealthController"

        status = payload[:status] || (payload[:exception] && ActionDispatch::ExceptionWrapper.status_code_for_exception(payload[:exception].first))
        level = status.to_i >= 500 ? :error : status.to_i >= 400 ? :warn : :info
        Sentry.logger.public_send(level, "#{payload[:controller]}##{payload[:action]}",
          controller: payload[:controller], action: payload[:action], method: payload[:method],
          status: status, duration_ms: event.duration.round(1))
      end

      def job(event)
        job = event.payload[:job]
        failed = event.payload[:exception_object].present?
        Sentry.logger.public_send(failed ? :error : :info, job.class.name,
          job_class: job.class.name, queue: job.queue_name, executions: job.executions,
          outcome: failed ? "échec" : "fait", duration_ms: event.duration.round(1))
      end
    end
  end
end
