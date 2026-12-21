module ErrorTracking
  # Avant Sentry : les en-têtes de trace du client choisiraient les requêtes mesurées et
  # écriraient dans les envois.
  class IgnoreClientTrace
    HEADERS = %w[HTTP_SENTRY_TRACE HTTP_BAGGAGE HTTP_TRACEPARENT].freeze

    def initialize(app)
      @app = app
    end

    def call(env)
      HEADERS.each { |header| env.delete(header) }
      @app.call(env)
    end
  end

  # Après Sentry : la sonde n'est pas une visite, elle ne compte pas dans la santé des versions.
  class NoSessionForHealthCheck
    def initialize(app)
      @app = app
    end

    def call(env)
      Sentry.get_current_scope.set_session(nil) if env["PATH_INFO"] == "/up" && Sentry.initialized?
      @app.call(env)
    end
  end
end
