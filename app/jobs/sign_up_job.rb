# Suite d'une inscription : crée le compte au besoin et écrit à son adresse.
class SignUpJob < AccountEmailJob
  private

  def process(email)
    user = User.find_or_create_by!(email: email)

    if user.activated?
      UserMailer.already_registered(user).deliver_now
    else
      user.touch # repousse la purge des comptes jamais activés
      UserMailer.activation(user).deliver_now
    end
  end
end
