require "test_helper"

class PurgeUnactivatedAccountsJobTest < ActiveJob::TestCase
  setup do
    User.update_all(created_at: 1.year.ago, updated_at: 1.year.ago)
    @carole = users(:carole)
  end

  test "supprime un compte jamais activé depuis plus de 30 jours, et lui seul" do
    assert_difference -> { User.count }, -1 do
      PurgeUnactivatedAccountsJob.perform_now
    end
    assert_not User.exists?(@carole.id)
  end

  test "garde un compte non activé de 30 jours ou moins" do
    @carole.update_columns(updated_at: 29.days.ago)
    assert_purges_nothing
  end

  test "garde un compte activé, même ancien et sans contenu" do
    @carole.update_columns(activated_at: 1.year.ago)
    assert_purges_nothing
  end

  test "garde un compte qui a du contenu, ou admin" do
    @carole.update_columns(team: "stop")
    visit = Visit.create!(user: @carole, restaurant: restaurants(:bistrot), **rated)
    assert_purges_nothing
    visit.destroy

    reaction = Reaction.create!(user: @carole, reactable: restaurants(:bistrot), emoji: "👍")
    assert_purges_nothing
    reaction.destroy

    restaurants(:en_attente).update!(user: @carole)
    assert_purges_nothing
    restaurants(:en_attente).update!(user: nil)

    @carole.update_columns(admin: true)
    assert_purges_nothing
  end

  test "une nouvelle inscription avec la même adresse repousse la purge" do
    SignUpJob.perform_now(SealedEmail.seal(@carole.email))
    assert_purges_nothing
  end

  test "la purge est planifiée chaque jour en production" do
    tasks = SolidQueue::Configuration.new(recurring_schedule_file: production_schedule).send(:recurring_tasks)
    task = tasks.find { |candidate| candidate.class_name == "PurgeUnactivatedAccountsJob" }
    assert task&.valid?, "tâche récurrente absente ou invalide"
    assert_in_delta 1.day, task.next_time - Time.current, 1.day
  end

  private

  def assert_purges_nothing
    assert_no_difference -> { User.count } do
      PurgeUnactivatedAccountsJob.perform_now
    end
  end

  # Solid Queue lit la section de l'environnement courant.
  def production_schedule
    schedule = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production")
    Rails.root.join("tmp/recurring_#{Process.pid}.yml").tap { |path| path.write({ "test" => schedule }.to_yaml) }
  end

  teardown { Rails.root.glob("tmp/recurring_#{Process.pid}.yml").each(&:delete) }
end
