# Suite d'un mot de passe oublié, hors de la requête pour que la réponse ne dépende
# pas de l'existence du compte.
class PasswordResetJob < ApplicationJob
  self.log_arguments = false # adresse e-mail

  def perform(email)
    user = User.activated.find_by(email: email)
    UserMailer.password_reset(user).deliver_now if user
  end
end
