# Suite d'une demande faite avec une adresse e-mail, hors de la requête pour que la
# réponse ne dépende pas de l'existence du compte. Les sous-classes définissent
# process(email).
class AccountEmailJob < ApplicationJob
  self.log_arguments = false

  # Remplace l'erreur du serveur d'envoi, dont le message peut citer l'adresse.
  class DeliveryFailed < StandardError; end

  # Clé de chiffrement changée : la demande est perdue, la personne peut la refaire.
  discard_on ActiveSupport::MessageEncryptor::InvalidMessage

  def self.request(email)
    perform_later(SealedEmail.seal(email))
  end

  def perform(sealed_email)
    process(SealedEmail.open(sealed_email))
  rescue Net::ProtocolError => error
    raise DeliveryFailed, error.class.name, cause: nil
  end
end
