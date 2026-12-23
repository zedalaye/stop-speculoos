require "test_helper"
require "open3"

# Suivi des erreurs et des performances (lib/error_tracking). Le SDK se branche au démarrage :
# les scénarios tournent dans un sous-processus qui démarre avec une fausse adresse SENTRY_DSN,
# pointant sur un serveur local qui accepte les connexions et ne répond jamais.
#
# Les marqueurs personnels sont tirés au hasard et passés par l'environnement : écrits ici, ils
# se retrouveraient dans les lignes de code source que Sentry joint aux erreurs.
class ErrorTrackingTest < ActiveSupport::TestCase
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
      "sentry-trace" => "#{"c" * 32}-#{"b" * 16}-0",
      "X-Forwarded-For" => marker.("CLIENT_IP"), "REMOTE_ADDR" => marker.("PROXY_IP")
    }
    attempt = lambda do |&request|
      request.call
    rescue StandardError
      # l'erreur provoquée, qui remonte en test
    end

    email = "#{marker.("EMAIL")}@example.com"

    # Un contrôleur qui échoue, avec un message qui cite une saisie.
    PagesController.define_method(:rules) do
      raise ArgumentError, "envoi impossible à #{ENV.fetch("MARKER_EMAIL")}@example.com, password: #{ENV.fetch("MARKER_PASSWORD")}"
    end

    results = { "initialized" => Sentry.initialized? }

    if Sentry.initialized?
      # Envoi réel, en arrière-plan, vers le serveur muet.
      Sentry.configuration.background_worker_threads = 1
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      attempt.call { session.get "/regles" }
      results["seconds_with_silent_server"] = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      # Attendre la fin de ces envois (délai de réponse dépassé) avant de changer de transport.
      executor = Sentry.background_worker.instance_variable_get(:@executor)
      sleep 0.05 until executor.completed_task_count >= executor.scheduled_task_count
      Sentry.configuration.background_worker_threads = 0

      # Puis un transport qui garde ce qui aurait été envoyé, octet pour octet.
      sent = []
      transport = Class.new(Sentry::Transport) { define_method(:send_data) { |data, *| sent << data } }
      Sentry.get_current_client.instance_variable_set(:@transport, transport.new(Sentry.configuration))
    end

    ActiveRecord::Base.transaction do
      User.create!(email: email, username: "essai-suivi", password: marker.("PASSWORD"), activated_at: Time.current, team: "stop")
      session.post "/sign_in", params: { email: email, password: marker.("PASSWORD") }, headers: headers
      results["signed_in"] = session.response.redirect?
      session.cookies["visiteur"] = marker.("COOKIE")

      grab = lambda do |scenario, &block|
        first = defined?(sent) && sent ? sent.size : 0
        attempt.call(&block)
        results[scenario] = sent ? sent.drop(first) : []
      end

      grab.call("controller") { session.get "/regles?q=#{marker.("QUERY")}", headers: headers }

      # La déconnexion échoue dans la base : un doublon, dont le détail cite l'adresse.
      SessionsController.define_method(:destroy) do
        User.transaction(requires_new: true) do
          User.insert!({ email: "#{ENV.fetch("MARKER_EMAIL")}@example.com", username: "autre", team: "stop" })
        end
      end
      grab.call("unique") { session.delete "/sign_out", params: { comment: marker.("BODY") }, headers: headers }

      # Une valeur citée par PostgreSQL : ici, le texte d'une note.
      SessionsController.define_method(:destroy) do
        User.transaction(requires_new: true) do
          User.connection.select_value("SELECT CAST(#{User.connection.quote(ENV.fetch("MARKER_NOTE"))} AS integer)")
        end
      end
      grab.call("sql") { session.delete "/sign_out", headers: headers }

      # Une erreur levée dans une vue, que Rails enveloppe.
      PagesHelper.define_method(:legal_duration) { |*| raise KeyError, "note introuvable : « #{ENV.fetch("MARKER_NOTE")} »" }
      grab.call("view") { session.get "/donnees-personnelles", headers: headers }
      PagesHelper.define_method(:legal_duration) { |*| "un an" }

      # Une page qui réussit : requêtes SQL avec des valeurs, cache, avertissements, appel sortant.
      outgoing = TCPServer.new("127.0.0.1", 0)
      received = Thread.new do
        client = outgoing.accept
        lines = []
        lines << client.gets until lines.last == "\r\n"
        client.write "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n"
        client.close
        lines.join
      end
      PagesController.define_method(:legal_notice) do
        Visit.where(comment: ENV.fetch("MARKER_NOTE")).to_a
        User.where("email = '#{ENV.fetch("MARKER_EMAIL")}@example.com' AND id > #{ENV.fetch("MARKER_SQL_NUMBER")}").to_a
        Rails.cache.read("limite:#{ENV.fetch("MARKER_PROXY_IP")}")
        Rails.logger.warn("[photos] envoi impossible pour #{ENV.fetch("MARKER_EMAIL")}@example.com")
        Rails.logger.warn("Texte libre : #{ENV.fetch("MARKER_NOTE")}")
        Rails.logger.info("[photos] information : #{ENV.fetch("MARKER_NOTE")}")
        Net::HTTP.get(URI("http://127.0.0.1:#{ENV.fetch("OUTGOING_PORT")}/"))
        render plain: "ok"
      end
      ENV["OUTGOING_PORT"] = outgoing.addr[1].to_s
      grab.call("page") { session.get "/mentions-legales?q=#{marker.("QUERY")}", headers: headers }
      results["outgoing"] = received.value

      grab.call("health") { session.get "/up", headers: headers }
      grab.call("not_found") { session.get "/restaurants/#{marker.("PATH")}", headers: headers }
      grab.call("unknown") { session.get "/#{marker.("PATH")}", headers: headers }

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
      grab.call("queue") { SolidQueue.on_thread_error.call(RuntimeError.new("base injoignable pour #{email}")) }

      raise ActiveRecord::Rollback
    end

    if Sentry.initialized?
      first = sent.size
      Sentry.get_current_client.log_event_buffer.flush
      Sentry.session_flusher&.flush
      sleep 0.05 until executor.completed_task_count >= executor.scheduled_task_count
      results["flushed"] = sent.drop(first)
      results["all"] = sent
    end

    puts "RESULTS #{results.to_json}"
  RUBY

  setup do
    # REVISION est à la racine, commune aux processus parallèles : un test de ce fichier à la fois.
    @lock = File.open(Rails.root.join("tmp/error_tracking_test.lock"), "w")
    @lock.flock(File::LOCK_EX)
    # Comme en production, où Hatchbox écrit le commit déployé : le décompte des sessions en a besoin.
    @revision = Rails.root.join("REVISION")
    @revision = nil if @revision.exist?
    @revision&.write("0123abc\n")
    @server = TCPServer.new("127.0.0.1", 0)
    @connections = []
    @accept = Thread.new do
      loop { @connections << @server.accept }
    rescue IOError
      # serveur fermé à la fin du test
    end
  end

  teardown do
    @revision&.delete
    @server.close
    @accept.join
    @connections.each(&:close)
    @lock.close
  end

  test "erreurs, traces, journaux et sessions partent, sans donnée personnelle" do
    markers = random_markers
    results = probe(markers, "SENTRY_DSN" => dsn, "SENTRY_TRACES_SAMPLE_RATE" => "1", "SENTRY_LOGS" => nil)

    assert results["initialized"]
    assert results["signed_in"]
    assert_operator results["seconds_with_silent_server"], :<, 1.5
    assert @connections.any?, "l'envoi en arrière-plan a joint le serveur"
    assert_equal 3, results["executions"], "le job a bien été retenté"

    everything = results["all"].join.downcase
    markers.each { |name, value| assert_not_includes everything, value.downcase, "#{name} a été envoyé" }
    assert_no_match(/c{32}|example\.com\/\?/, everything)

    items = results["all"].flat_map { |envelope| items(envelope) }
    assert_equal %w[event log sessions transaction], items.map(&:first).uniq.sort
    release = Rails.root.join("REVISION").read.strip
    assert items.filter_map { |type, payload| payload["release"] if type == "event" }.all?(release)

    errors = %w[controller unique sql view job queue].to_h do |scenario|
      events = results[scenario].flat_map { |envelope| items(envelope) }.filter_map { |type, payload| payload if type == "event" }
      assert_equal 1, events.size, "un seul envoi par erreur (#{scenario})"
      [ scenario, events.first ]
    end
    assert_error_events(errors)
    assert_transactions(results)
    assert_logs(items.filter_map { |type, payload| payload["items"] if type == "log" }.flatten)

    sessions = items.filter_map { |type, payload| payload if type == "sessions" }
    assert sessions.any?, "le décompte des sessions part"
    sessions.each do |payload|
      assert_equal %w[aggregates attrs], payload.keys.sort
      assert_equal %w[environment release], payload["attrs"].keys.sort
      payload["aggregates"].each { |aggregate| assert_equal %w[errored exited started], aggregate.keys.sort }
    end

    assert_match(/\AGET \/ HTTP/, results["outgoing"])
    assert_no_match(/sentry|baggage|traceparent/i, results["outgoing"], "aucun en-tête de trace vers un tiers")
  end

  test "SENTRY_TRACES_SAMPLE_RATE=0 et SENTRY_LOGS=0 coupent les traces et les journaux" do
    results = probe(random_markers, "SENTRY_DSN" => dsn, "SENTRY_TRACES_SAMPLE_RATE" => "0", "SENTRY_LOGS" => "0")

    types = results["all"].flat_map { |envelope| items(envelope) }.map(&:first).uniq.sort
    assert_equal %w[event sessions], types
  end

  test "sans SENTRY_DSN, ou avec une adresse illisible, rien n'est initialisé ni envoyé" do
    assert_not Sentry.initialized?

    [ nil, "", "pas une adresse" ].each do |value|
      results = probe(random_markers, "SENTRY_DSN" => value)
      assert_not results["initialized"], value.inspect
      assert_equal 3, results["executions"]
    end
    assert_empty @connections
  end

  private

  def assert_error_events(errors)
    controller = errors["controller"]
    assert_equal "PagesController#rules", controller["transaction"]
    assert_equal [ "ArgumentError", "envoi impossible à [e-mail], password: [masqué]" ], exceptions(controller).last
    assert_equal({ "method" => "GET", "url" => "/regles" }, controller["request"])
    assert_empty controller.fetch("user", {})
    assert_empty controller.fetch("extra", {})
    assert_equal %w[runtime trace], controller["contexts"].keys.sort
    assert_nil controller["breadcrumbs"]
    assert_nil controller["server_name"]
    assert_nil controller["modules"]
    assert controller["exception"]["values"].last["stacktrace"]["frames"].none? { |frame| frame["vars"] }

    assert_match(/unique constraint "index_users_on_email"/, exceptions(errors["unique"]).first.last)
    assert_match(/invalid input syntax for type integer: \[masqué\]\z/, exceptions(errors["sql"]).first.last)
    assert_equal "PagesController#privacy", errors["view"]["transaction"]
    assert_match(/note introuvable : \[masqué\]\z/, exceptions(errors["view"]).first.last)

    job = errors["job"]
    assert_equal "EssaiJob", job["transaction"]
    assert_match(/\Aundefined method 'methode_absente' for nil/, exceptions(job).last.last)
    assert_equal %w[job_class job_id provider_job_id queue], job["contexts"]["active_job"].keys.sort
    assert_equal "essai", job["tags"]["queue"]

    assert_equal "base injoignable pour [e-mail]", exceptions(errors["queue"]).last.last
  end

  def assert_transactions(results)
    transaction = lambda do |scenario|
      results[scenario].flat_map { |envelope| items(envelope) }.filter_map { |type, payload| payload if type == "transaction" }
    end
    assert_empty transaction.("health"), "la sonde n'est pas mesurée"
    assert_empty transaction.("not_found")
    assert_empty transaction.("unknown"), "pas de nom tiré de l'adresse"
    assert transaction.("job").any? { |payload| payload["transaction"] == "EssaiJob" }

    page = transaction.("page").sole
    assert_equal "PagesController#legal_notice", page["transaction"]
    assert_equal({ "method" => "GET", "url" => "/mentions-legales" }, page["request"])
    assert_not_equal "c" * 32, page["contexts"]["trace"]["trace_id"], "la trace du client est ignorée"

    operations = page["spans"].map { |span| span["op"] }.uniq
    assert_includes operations, "db.sql.active_record"
    assert_includes operations, "view.process_action.action_controller"
    assert_includes operations, "cache.get"
    queries = page["spans"].filter_map { |span| span["description"] if span["op"] == "db.sql.active_record" }
    assert queries.any? { |query| query.include?("email = ? AND id > ?") }, queries.inspect
    page["spans"].each do |span|
      assert_empty span.keys - %w[trace_id span_id parent_span_id start_timestamp timestamp op status origin data description]
      assert_empty span["data"].keys - %w[db.system code.filepath code.lineno code.function method cache.hit]
    end
  end

  def assert_logs(logs)
    allowed = ErrorTracking::Scrub::LOG_ATTRIBUTES
    logs.each { |log| assert_empty log["attributes"].keys - allowed }

    page = logs.find { |log| log["body"] == "PagesController#legal_notice" }
    assert_equal [ "PagesController", "legal_notice", "GET", 200 ],
      page["attributes"].values_at("controller", "action", "method", "status").map { |attribute| attribute["value"] }
    assert page["attributes"].key?("duration_ms")

    job = logs.find { |log| log["body"] == "EssaiJob" }
    assert_equal "essai", job["attributes"]["queue"]["value"]
    assert logs.any? { |log| log["body"] == "[photos] envoi impossible pour [e-mail]" && log["level"] == "warn" }
    assert logs.none? { |log| log["body"].include?("Texte libre") || log["body"].include?("information") }
    assert logs.none? { |log| log["body"].start_with?("Rails::Health") }
  end

  def dsn
    "http://cle@127.0.0.1:#{@server.addr[1]}/1"
  end

  # La note, le nom de l'adresse et le mot de passe sont faits de lettres seules : seules les
  # règles de masquage, et non leur forme de jeton, peuvent les retenir. Le nombre cité dans une
  # requête SQL est assez long pour ne pas se trouver par hasard dans un identifiant ou une date.
  def random_markers
    word = -> { Array.new(9) { ("a".."z").to_a.sample }.join }
    tokens = %w[QUERY BODY COOKIE AGENT REFERER AUTHORIZATION REQUEST_ID BAGGAGE PATH ARGUMENT].to_h { |name| [ name, "zz#{SecureRandom.hex(8)}" ] }
    tokens.merge("EMAIL" => word.(), "PASSWORD" => "#{word.()}#{word.()}", "NOTE" => "#{word.()} #{word.()}",
      "SQL_NUMBER" => rand((10**23)...(10**24)).to_s,
      "CLIENT_IP" => "203.0.113.#{rand(1..254)}", "PROXY_IP" => "198.51.100.#{rand(1..254)}")
  end

  def probe(markers, env)
    env = env.merge(markers.transform_keys { |name| "MARKER_#{name}" }).merge("RAILS_ENV" => "test")
    output, status = Open3.capture2e(env, Rails.root.join("bin/rails").to_s, "runner", SCRIPT, chdir: Rails.root.to_s)
    results = output[/^RESULTS (.*)$/, 1]
    assert status.success? && results, "bin/rails runner a échoué :\n#{output}"
    JSON.parse(results)
  end

  # Une enveloppe : ses en-têtes, puis l'en-tête et le contenu de chaque élément.
  def items(envelope)
    headers, *lines = envelope.lines.map { |line| JSON.parse(line) }
    assert_nil headers["trace"]
    lines.each_slice(2).map { |item, payload| [ item["type"], payload ] }
  end

  def exceptions(event)
    event["exception"]["values"].map { |value| value.values_at("type", "value") }
  end
end
