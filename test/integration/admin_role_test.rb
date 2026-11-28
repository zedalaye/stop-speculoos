require "test_helper"

# Le rôle admin ne s'obtient que par la tâche admin:grant, jamais par un formulaire.
class AdminRoleTest < ActionDispatch::IntegrationTest
  test "l'inscription ignore admin" do
    post sign_up_path, params: { user: { email: "dora@example.com", username: "dora", admin: true } }
    assert_not User.find_by!(email: "dora@example.com").admin?
  end

  test "l'activation ignore admin" do
    carole = users(:carole)
    patch activate_path(carole.generate_token_for(:activation)),
      params: { user: { password: "assez-long", password_confirmation: "assez-long", admin: true } }
    assert carole.reload.activated?
    assert_not carole.admin?
  end

  test "la réinitialisation du mot de passe ignore admin" do
    alice = users(:alice)
    patch password_reset_path(alice.generate_token_for(:password_reset)),
      params: { user: { password: "tout-nouveau", password_confirmation: "tout-nouveau", admin: true } }
    assert alice.reload.authenticate("tout-nouveau")
    assert_not alice.admin?
  end
end
