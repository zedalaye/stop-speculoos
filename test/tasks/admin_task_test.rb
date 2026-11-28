require "test_helper"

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

  private

  def run_task(name, email)
    capture_io { Rake::Task[name].execute(Rake::TaskArguments.new([ :email ], [ email ])) }.first
  end

  def assert_aborts(name, email, message)
    _out, err = capture_io do
      assert_raises(SystemExit) { Rake::Task[name].execute(Rake::TaskArguments.new([ :email ], [ email ])) }
    end
    assert_match message, err
  end
end
