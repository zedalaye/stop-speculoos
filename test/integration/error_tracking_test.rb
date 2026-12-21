require "test_helper"
require "open3"

# Suivi des erreurs (config/initializers/sentry.rb). Le SDK se branche au démarrage : les
# scénarios tournent dans un sous-processus qui démarre avec une fausse adresse SENTRY_DSN,
# pointant sur un serveur local qui accepte les connexions et ne répond jamais.
#
# Les marqueurs personnels sont tirés au hasard et passés par l'environnement : écrits ici, ils
# se retrouveraient dans les lignes de code source que Sentry joint aux erreurs.
class ErrorTrackingTest < ActiveSupport::TestCase
  MARKERS = %w[QUERY BODY COOKIE AGENT REFERER AUTHORIZATION REQUEST_ID BAGGAGE PATH EMAIL USERNAME MESSAGE ARGUMENT SQL].freeze

  SCRIPT = <<~'RUBY'.freeze
    marker = ->(name) { ENV.fetch("MARKER_#{name}") }
    session = ActionDispatch::Integration::Session.new(Rails.application)
    # La session d'intégration charge ActiveSupport::TestCase, qui fait empiler les contextes
    # d'exécution : hors d'un test, ils seraient dépilés de trop. Comme en production.
    ActiveSupport::ExecutionContext.nestable = false
    headers = {
      "User-Agent" => marker.("AGENT"), "Referer" => "https://exemple.test/?q=#{marker.("REFERER")}",
      "Authorization" => "Bearer #{marker.("AUTHORIZATION")}", "X-Request-Id" => marker.("REQUEST_ID"),
      "baggage" => "sentry-trace_id=#{"a" * 32},sentry-user_segment=#{marker.("BAGGAGE")}",
      "sentry-trace" => "#{"a" * 32}-#{"b" * 16}-1",
      "X-Forwarded-For" => ENV.fetch("CLIENT_IP"), "REMOTE_ADDR" => ENV.fetch("PROXY_IP")
    }
    attempt = lambda do |&request|
      request.call
    rescue StandardError
      # l'erreur provoquée, qui remonte en test
    end

    # Un contrôleur qui échoue, avec un message qui cite une saisie.
    PagesController.define_method(:rules) { raise ArgumentError, ENV.fetch("MARKER_MESSAGE") }

    results = { "initialized" => Sentry.initialized? }

    if Sentry.initialized?
      # Envoi réel, en arrière-plan, vers le serveur muet.
      Sentry.configuration.background_worker_threads = 1
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      attempt.call { session.get "/regles" }
      results["seconds_with_silent_server"] = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      # Attendre la fin de cet envoi (délai de réponse dépassé) avant de changer de transport.
      executor = Sentry.background_worker.instance_variable_get(:@executor)
      sleep 0.05 until executor.completed_task_count.positive?
      Sentry.configuration.background_worker_threads = 0

      # Puis un transport qui garde ce qui aurait été envoyé, octet pour octet.
      sent = []
      transport = Class.new(Sentry::Transport) { define_method(:send_data) { |data, *| sent << data } }
      Sentry.get_current_client.instance_variable_set(:@transport, transport.new(Sentry.configuration))
    end

    ActiveRecord::Base.transaction do
      email = "#{marker.("EMAIL")}@example.com"
      User.create!(email: email, username: marker.("USERNAME")[0, 20], password: "mot-de-passe-long", activated_at: Time.current, team: "stop")
      session.post "/sign_in", params: { email: email, password: "mot-de-passe-long" }, headers: headers
      results["signed_in"] = session.response.redirect?
      session.cookies["visiteur"] = marker.("COOKIE")

      grab = lambda do |scenario, &block|
        first = defined?(sent) && sent ? sent.size : 0
        attempt.call(&block)
        results[scenario] = sent ? sent.drop(first) : []
      end

      grab.call("controller") { session.get "/regles?q=#{marker.("QUERY")}", headers: headers }

      # La déconnexion échoue dans la base, avec une requête qui cite une saisie.
      SessionsController.define_method(:destroy) do
        User.transaction(requires_new: true) do
          User.connection.select_value("SELECT CAST(#{User.connection.quote(ENV.fetch("MARKER_SQL"))} AS integer)")
        end
      end
      grab.call("sql") { session.delete "/sign_out", params: { comment: marker.("BODY") }, headers: headers }

      # Une erreur levée dans une vue, que Rails enveloppe.
      PagesHelper.define_method(:legal_duration) { |*| raise KeyError, ENV.fetch("MARKER_MESSAGE") }
      grab.call("view") { session.get "/donnees-personnelles", headers: headers }

      grab.call("not_found") { session.get "/restaurants/#{marker.("PATH")}", headers: headers }

      # Les jobs passent par Solid Queue, comme avec un processus qui les exécute.
      ActiveJob::Base.queue_adapter = :solid_queue
      worker = SolidQueue::Process.register(kind: "Worker", pid: Process.pid, name: "essai-#{Process.pid}")
      work = lambda do
        executions = 0
        while (claimed = SolidQueue::ReadyExecution.claim("essai", 1, worker.id)).any?
          claimed.each do |execution|
            executions += 1
            execution.perform
          rescue StandardError => error
            SolidQueue.on_thread_error.call(error)
          end
        end
        executions
      end

      job = Class.new(ApplicationJob) do
        def self.name = "EssaiJob"
        queue_as :essai
        retry_on NoMethodError, wait: 0, attempts: 3
        def perform(_argument) = nil.methode_absente
      end
      Object.const_set(:EssaiJob, job)
      grab.call("job") do
        EssaiJob.perform_later(marker.("ARGUMENT"))
        results["executions"] = work.call
      end

      # Une panne de Solid Queue hors d'un job.
      grab.call("queue") { SolidQueue.on_thread_error.call(RuntimeError.new(marker.("MESSAGE"))) }

      raise ActiveRecord::Rollback
    end

    puts "RESULTS #{results.to_json}"
  RUBY

  setup do
    @server = TCPServer.new("127.0.0.1", 0)
    @connections = []
    @accept = Thread.new do
      loop { @connections << @server.accept }
    rescue IOError
      # serveur fermé à la fin du test
    end
  end

  teardown do
    @server.close
    @accept.join
    @connections.each(&:close)
  end

  test "les erreurs de contrôleur et de job partent, une seule fois et sans donnée personnelle" do
    markers = MARKERS.to_h { |name| [ name, "zz#{SecureRandom.hex(8)}" ] }
    ips = [ "203.0.113.#{rand(1..254)}", "198.51.100.#{rand(1..254)}" ]
    results = probe(markers, ips, "SENTRY_DSN" => "http://cle@127.0.0.1:#{@server.addr[1]}/1")

    assert results["initialized"]
    assert results["signed_in"]
    assert_operator results["seconds_with_silent_server"], :<, 1.5
    assert @connections.any?, "l'envoi en arrière-plan a joint le serveur"
    assert_equal 3, results["executions"], "le job a bien été retenté"
    assert_empty results["not_found"], "les 404 ne partent pas"

    sent = results.values_at("controller", "sql", "view", "job", "queue").map do |envelopes|
      assert_equal 1, envelopes.size, "un seul envoi par erreur"
      envelopes.first
    end
    (markers.values + ips).each do |marker|
      sent.each { |envelope| assert_not_includes envelope.downcase, marker.downcase, "#{markers.key(marker) || "IP"} a été envoyé" }
    end

    controller, sql, view, job, queue = sent.map { |envelope| event(envelope) }

    assert_equal "PagesController#rules", controller["transaction"]
    assert_equal [ "ArgumentError", "[message retiré]" ], exceptions(controller).last
    assert_equal({ "method" => "GET" }, controller["request"])
    assert_equal "test", controller["environment"]
    assert_empty controller.fetch("user", {})
    assert_empty controller.fetch("extra", {})
    assert_equal %w[runtime], controller["contexts"].keys
    assert_nil controller["breadcrumbs"]
    assert_nil controller["server_name"]
    assert_nil controller["modules"]
    assert controller["exception"]["values"].last["stacktrace"]["frames"].none? { |frame| frame["vars"] }

    assert_equal "SessionsController#destroy", sql["transaction"]
    assert_equal [ "[message retiré]" ], exceptions(sql).map(&:last).uniq

    assert_equal "PagesController#privacy", view["transaction"]
    assert_equal %w[KeyError ActionView::Template::Error], exceptions(view).map(&:first).uniq

    assert_equal "EssaiJob", job["transaction"]
    assert_equal [ "NoMethodError", "undefined method 'methode_absente' for nil" ], exceptions(job).last
    assert_equal %w[job_class job_id provider_job_id queue], job["contexts"]["active_job"].keys.sort
    assert_equal "essai", job["tags"]["queue"]

    assert_equal [ "RuntimeError", "[message retiré]" ], exceptions(queue).last
  end

  test "sans SENTRY_DSN, ou avec une adresse illisible, rien n'est initialisé ni envoyé" do
    assert_not Sentry.initialized?
    markers = MARKERS.to_h { |name| [ name, "zz#{SecureRandom.hex(8)}" ] }

    [ nil, "", "pas une adresse" ].each do |dsn|
      results = probe(markers, [ "203.0.113.1", "198.51.100.1" ], "SENTRY_DSN" => dsn)
      assert_not results["initialized"], dsn.inspect
      assert_equal 3, results["executions"]
    end
    assert_empty @connections
  end

  test "la version est le commit du fichier REVISION, sinon rien" do
    Dir.mktmpdir do |directory|
      file = File.join(directory, "REVISION")
      assert_nil ErrorTracking.revision(file)
      File.write(file, "0123abc\n")
      assert_equal "0123abc", ErrorTracking.revision(file)
    end
  end

  private

  def probe(markers, ips, env)
    env = env.merge(markers.transform_keys { |name| "MARKER_#{name}" })
    env.merge!("RAILS_ENV" => "test", "CLIENT_IP" => ips.first, "PROXY_IP" => ips.last)
    output, status = Open3.capture2e(env, Rails.root.join("bin/rails").to_s, "runner", SCRIPT, chdir: Rails.root.to_s)
    results = output[/^RESULTS (.*)$/, 1]
    assert status.success? && results, "bin/rails runner a échoué :\n#{output}"
    JSON.parse(results)
  end

  # Une enveloppe : ses en-têtes, puis l'en-tête et le contenu de chaque élément.
  def event(envelope)
    headers, item, payload = envelope.lines.map { |line| JSON.parse(line) }
    assert_equal "event", item["type"]
    assert_nil headers["trace"]
    payload
  end

  def exceptions(event)
    event["exception"]["values"].map { |value| value.values_at("type", "value") }
  end
end
