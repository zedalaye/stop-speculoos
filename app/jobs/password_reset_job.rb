# Suite d'un mot de passe oublié : écrit au compte activé, s'il existe.
class PasswordResetJob < AccountEmailJob
  private

  def process(email)
    user = User.activated.find_by(email: email)
    UserMailer.password_reset(user).deliver_now if user
  end
end
