require "test_helper"
require "rake"

class AdminTaskTest < ActiveSupport::TestCase
  setup { Rails.application.load_tasks unless Rake::Task.task_defined?("admin:grant") }

  test "admin:grant nomme un compte activé, admin:revoke retire le rôle" do
    assert_match(/alice est admin/, run_task("admin:grant", "ALICE@example.com"))
    assert users(:alice).reload.admin?

    assert_match(/alice n'est plus admin/, run_task("admin:revoke", "alice@example.com"))
    assert_not users(:alice).reload.admin?
  end

  test "admin:grant refuse un compte non activé" do
    assert_aborts("admin:grant", "carole@example.com", /pas activé/)
    assert_not users(:carole).reload.admin?
  end

  test "un compte inconnu ou une adresse absente sont refusés" do
    assert_aborts("admin:grant", "inconnu@example.com", /Aucun compte/)
    assert_aborts("admin:grant", nil, /Usage/)
    assert_aborts("admin:revoke", "", /Usage/)
  end

  test "admin:grant refuse un compte suspendu" do
    users(:alice).suspend!
    assert_aborts("admin:grant", "alice@example.com", /suspendu/)
    assert_not users(:alice).reload.admin?
  end

  test "admin:suspend ferme un compte, admin:unsuspend le rétablit, par adresse ou par pseudo" do
    UserSession.start(users(:alice))
    assert_match(/Compte suspendu : alice/, run_task("admin:suspend", " ALICE@example.com"))
    assert users(:alice).reload.suspended?
    assert_empty users(:alice).user_sessions
    assert_aborts("admin:suspend", "alice", /déjà suspendu/)

    assert_match(/Compte rétabli : alice/, run_task("admin:unsuspend", "Alice"))
    assert_not users(:alice).reload.suspended?
    assert_aborts("admin:unsuspend", "alice", /n'est pas suspendu/)
  end

  test "admin:suspend accepte un compte non activé, et refuse le dernier admin" do
    assert_equal "Compte suspendu. Son contenu reste en place.\n", run_task("admin:suspend", "carole@example.com")
    assert_aborts("admin:suspend", "diane", /dernier admin/)
    assert_not users(:diane).reload.suspended?
  end

  test "admin:reset_username remplace le pseudo" do
    assert_match(/Nouveau pseudo : membre-\d{6}/, run_task("admin:reset_username", "alice"))
    assert_match(/\Amembre-/, users(:alice).reload.username)
    assert_aborts("admin:reset_username", "carole@example.com", /pas encore de pseudo/)
  end

  test "un compte inconnu ou absent est refusé par les tâches de suspension" do
    %w[admin:suspend admin:unsuspend admin:reset_username].each do |task|
      assert_aborts(task, "inconnu", /Aucun compte/)
      assert_aborts(task, "", /Usage : .*#{task}/)
    end
  end

  private

  def run_task(name, login)
    capture_io { execute(name, login) }.first
  end

  def assert_aborts(name, login, message)
    _out, err = capture_io { assert_raises(SystemExit) { execute(name, login) } }
    assert_match message, err
  end

  def execute(name, login)
    task = Rake::Task[name]
    task.execute(Rake::TaskArguments.new(task.arg_names, [ login ]))
  end
end
