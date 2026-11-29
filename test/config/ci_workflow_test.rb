require "test_helper"

class CiWorkflowTest < ActiveSupport::TestCase
  JOBS = YAML.load_file(Rails.root.join(".github/workflows/ci.yml")).fetch("jobs").freeze

  # Contrôles obligatoires sur main : les renommer bloquerait toutes les PR.
  REQUIRED = [
    "Sécurité Ruby (brakeman, bundler-audit)", "Sécurité JS (importmap audit)", "Style (rubocop)", "Démarrage (PostgreSQL 19, schéma, zeitwerk)",
    "Tests (minitest, PostgreSQL 19)", "Secrets (gitleaks)", "Workflows et versions (actionlint, Ruby de mise.toml)"
  ].freeze

  test "les noms des contrôles ne changent pas" do
    assert_equal REQUIRED.sort, JOBS.values.pluck("name").sort
  end

  test "des tests bloqués sont interrompus avant la fin du job" do
    job = JOBS.fetch("test")
    run = job.fetch("steps").filter_map { |step| step["run"] }.grep(%r{bin/rails test}).sole
    seconds = run[/\Atimeout .*--signal=INT .* (\d+) bin\/rails test/, 1]
    assert seconds, run
    assert_operator seconds.to_i.seconds, :<, job.fetch("timeout-minutes").minutes / 2
  end
end
