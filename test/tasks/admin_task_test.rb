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

  test "admin:delete_account montre le compte, puis le supprime si l'adresse est retapée" do
    users(:alice).suspend!
    visits_count = users(:alice).visits.count
    output = typing(" Alice@Example.com\n") { run_task("admin:delete_account", " ALICE@example.com") }
    assert_match(/Compte : alice, #{visits_count} visite/, output)
    assert_match(/Compte supprimé/, output)
    assert_not User.exists?(users(:alice).id)
    assert_empty Visit.where(user_id: users(:alice).id)

    action = ModerationAction.sole
    assert_equal [ "delete_account", nil, "User", users(:alice).id ], [ action.action, action.admin_id, action.subject_type, action.subject_id ]
    assert_no_match(/alice|example/, action.attributes.to_s)
  end

  test "admin:delete_account : une autre adresse, ou rien, ne supprime rien" do
    [ "bob@example.com\n", "alice\n", "\n", "" ].each do |typed|
      typing(typed) { assert_aborts("admin:delete_account", "alice@example.com", /pas la même adresse/) }
    end
    assert User.exists?(users(:alice).id)
    assert_empty ModerationAction.all
  end

  test "admin:delete_account refuse un pseudo, un compte absent et le dernier admin, sans rien au journal" do
    assert_aborts("admin:delete_account", "bob", /Aucun compte/)
    assert_aborts("admin:delete_account", "", /Usage : .*admin:delete_account/)
    typing("diane@example.com\n") { assert_aborts("admin:delete_account", "diane@example.com", /dernier admin/) }
    assert User.exists?(users(:diane).id)
    assert_empty ModerationAction.all
  end

  test "admin:delete_account : sans journal, rien n'est supprimé" do
    with_failing_journal { typing("alice@example.com\n") { run_task("admin:delete_account", "alice@example.com") } }
    assert User.exists?(users(:alice).id)
  end

  test "chaque tâche qui change un compte est inscrite au journal, sans admin" do
    %w[admin:grant admin:grant admin:suspend admin:unsuspend admin:revoke admin:revoke admin:reset_username].each { |task| run_task(task, "alice@example.com") }
    assert_aborts("admin:unsuspend", "alice@example.com", /n'est pas suspendu/)
    assert_aborts("admin:suspend", "diane@example.com", /dernier admin/)

    assert_equal %w[grant suspend unsuspend revoke reset_username], ModerationAction.order(:id).pluck(:action)
    assert_equal [ [ nil, "User", users(:alice).id ] ], ModerationAction.distinct.pluck(:admin_id, :subject_type, :subject_id)
  end

  test "sans journal, une tâche ne change rien" do
    users(:bob).update!(admin: true)
    users(:bob).suspend!
    assert_no_changes -> { User.order(:id).map(&:attributes) } do
      { "admin:grant" => "alice", "admin:revoke" => "diane", "admin:suspend" => "alice", "admin:unsuspend" => "bob", "admin:reset_username" => "alice" }.each do |task, name|
        with_failing_journal { run_task(task, "#{name}@example.com") }
      end
    end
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

  # Ce que la personne tape quand la tâche le demande.
  def typing(text)
    original, $stdin = $stdin, StringIO.new(text)
    yield
  ensure
    $stdin = original
  end

  def execute(name, login)
    task = Rake::Task[name]
    task.execute(Rake::TaskArguments.new(task.arg_names, [ login ]))
  end
end
