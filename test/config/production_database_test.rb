require "test_helper"
require "open3"

# Production : une seule base, donnée par DATABASE_URL, pour les données, les jobs, le
# cache et Action Cable.
class ProductionDatabaseTest < ActiveSupport::TestCase
  parallelize(workers: 1)

  URL = "postgres://compte:secret@base.invalid:5433/fournie_par_hatchbox".freeze

  SCRIPT = <<~RUBY.freeze
    Rails.application.eager_load!
    config = ActiveRecord::Base.configurations.configs_for(env_name: "production")
    puts({
      names: config.map(&:name),
      database: config.first.database,
      host: config.first.host,
      pools: [ SolidQueue::Record, SolidCache::Record, SolidCable::Record ].map { |record| record.connection_db_config.database }.uniq,
      queue_adapter: ActiveJob::Base.queue_adapter_name,
      cache_stores: [ Rails.cache, ApplicationController.cache_store, SessionsController.cache_store ].map { |store| store.class.name }.uniq,
      cable: ActionCable.server.config.cable.slice("adapter", "connects_to")
    }.to_json)
  RUBY

  test "toutes les données sont dans la base de DATABASE_URL" do
    config = boot_production
    assert_equal [ "primary" ], config["names"]
    assert_equal "fournie_par_hatchbox", config["database"]
    assert_equal "base.invalid", config["host"]
    assert_equal [ "fournie_par_hatchbox" ], config["pools"]
  end

  test "jobs, cache et câble persistants, partagés entre processus" do
    config = boot_production
    assert_equal "solid_queue", config["queue_adapter"]
    assert_equal [ "SolidCache::Store" ], config["cache_stores"]
    assert_equal({ "adapter" => "solid_cable" }, config["cable"])
  end

  test "un compteur de rate_limit est commun à deux magasins Solid Cache" do
    # Expiration par job : celle par défaut se fait de temps en temps dans un thread, qui peut
    # bloquer les tests, dont les fixtures partagent une seule connexion.
    first, second = Array.new(2) { ActiveSupport::Cache.lookup_store(:solid_cache_store, namespace: "test", expiry_method: :job) }
    assert_equal [ :job, :job ], [ first, second ].map(&:expiry_method)
    assert_equal [ 1, 2, 3 ], [ first, second, first ].map { |store| store.increment("compteur", 1, expires_in: 1.hour) }

    travel 61.minutes do
      assert_equal 1, second.increment("compteur", 1, expires_in: 1.hour)
    end
  end

  test "Solid Queue enregistre un job dans la base principale" do
    assert_difference -> { SolidQueue::ReadyExecution.count } do
      SolidQueue::Job.enqueue(SignUpJob.new(SealedEmail.seal("dora@example.com")))
    end
  end

  private

  def boot_production
    env = { "RAILS_ENV" => "production", "SECRET_KEY_BASE_DUMMY" => "1", "DATABASE_URL" => URL, "APP_HOST" => nil, "RESEND_API_KEY" => nil }
    output, status = Open3.capture2e(env, Rails.root.join("bin/rails").to_s, "runner", SCRIPT, chdir: Rails.root.to_s)
    assert status.success?, "bin/rails runner (production) a échoué :\n#{output}"
    JSON.parse(output.lines.last)
  end
end
