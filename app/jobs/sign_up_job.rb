# Suite d'une inscription, hors de la requête pour que la réponse ne dépende pas de
# l'existence du compte : crée le compte au besoin et écrit à son adresse.
class SignUpJob < ApplicationJob
  self.log_arguments = false # adresse e-mail

  def perform(email)
    user = User.find_or_create_by!(email: email)

    if user.activated?
      UserMailer.already_registered(user).deliver_now
    else
      UserMailer.activation(user).deliver_now
    end
  end
end
