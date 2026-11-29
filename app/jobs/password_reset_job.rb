# Suite d'un mot de passe oublié : écrit au compte activé et non suspendu, s'il existe. Le
# plafond ne compte donc que de vrais envois, et la réponse à la demande n'en dépend pas.
class PasswordResetJob < AccountEmailJob
  private

  def process(email)
    user = User.active.find_by(email: email)
    UserMailer.password_reset(user).deliver_now if user && EmailBudget.password_reset.spend
  end
end
