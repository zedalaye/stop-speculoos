# Adresse e-mail chiffrée, pour les arguments des jobs : la table des jobs, les jobs en
# échec et les logs ne contiennent pas d'adresse lisible. Deux chiffrements d'une même
# adresse diffèrent.
module SealedEmail
  class << self
    def seal(email)
      encryptor.encrypt_and_sign(email)
    end

    # ActiveSupport::MessageEncryptor::InvalidMessage si la valeur n'est pas de nous.
    def open(sealed)
      encryptor.decrypt_and_verify(sealed)
    end

    private

    def encryptor
      @encryptor ||= begin
        length = ActiveSupport::MessageEncryptor.key_len("aes-256-gcm")
        key = Rails.application.key_generator.generate_key("sealed e-mail in jobs", length)
        ActiveSupport::MessageEncryptor.new(key, cipher: "aes-256-gcm", serializer: JSON)
      end
    end
  end
end
