# Connexion ouverte. Le cookie ne porte qu'un jeton aléatoire, dont la base garde
# l'empreinte : supprimer la ligne (déconnexion, changement de mot de passe) rend tout
# cookie copié inutilisable. Ni adresse IP ni navigateur ne sont enregistrés.
class UserSession < ApplicationRecord
  IDLE_LIMIT = 14.days      # sans utilisation
  AGE_LIMIT = 60.days       # depuis la connexion
  TOUCH_INTERVAL = 1.hour   # pas d'écriture à chaque requête

  belongs_to :user

  scope :active, -> { where(last_used_at: IDLE_LIMIT.ago.., created_at: AGE_LIMIT.ago..) }
  scope :expired, -> { where.not(id: active) }

  class << self
    # Ouvre une connexion et renvoie son jeton, à mettre dans le cookie. Introuvable si le
    # compte vient d'être supprimé.
    def start(user)
      token = SecureRandom.base58(32)
      create!(user: user, token_digest: digest(token), last_used_at: Time.current)
      token
    rescue ActiveRecord::InvalidForeignKey
      raise ActiveRecord::RecordNotFound
    end

    # Connexion valable pour ce jeton, ou nil.
    def resume(token)
      return unless token.is_a?(String)

      session = active.joins(:user).merge(User.active).includes(:user).find_by(token_digest: digest(token))
      session&.tap(&:mark_as_used)
    end

    # Connexion encore ouverte, relue et verrouillée en base.
    def open?(token, user)
      active.where(user: user, token_digest: digest(token)).lock.ids.any?
    end

    def stop(token)
      where(token_digest: digest(token)).delete_all if token.is_a?(String)
    end

    private

    def digest(token)
      Digest::SHA256.hexdigest(token)
    end
  end

  def mark_as_used
    update_columns(last_used_at: Time.current) if last_used_at < TOUCH_INTERVAL.ago
  end
end
