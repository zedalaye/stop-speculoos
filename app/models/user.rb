class User < ApplicationRecord
  has_secure_password validations: false  # We'll handle password validation manually

  EMAIL_MAX_LENGTH = 254
  MAX_PASSWORD_BYTES = ActiveModel::SecurePassword::MAX_PASSWORD_LENGTH_ALLOWED
  PASSWORD_RESET_DELAY = 15.minutes
  ACTIVATION_DELAY = 30.days
  TEAM_CHANGE_DELAY = 30.days

  has_many :user_sessions, dependent: :delete_all
  has_many :visits, dependent: :destroy
  has_many :reactions, dependent: :destroy
  has_many :restaurants, dependent: :nullify
  has_many :visited_restaurants, through: :visits, source: :restaurant

  normalizes :email, with: ->(email) { email.strip.downcase }
  normalizes :username, with: ->(username) { Username.normalize(username) }

  validates :email, presence: true, uniqueness: { case_sensitive: false }, length: { maximum: EMAIL_MAX_LENGTH }, format: { with: URI::MailTo::EMAIL_REGEXP }
  # Le pseudo se choisit à l'activation : demandé à l'inscription, sa disponibilité
  # révélerait si l'adresse saisie avait déjà un compte.
  validates :username, presence: true, if: :activated?
  validates :username, uniqueness: { case_sensitive: false }, length: { minimum: 3, maximum: 20 }, allow_blank: true
  # Vérifié quand le pseudo change : un ancien pseudo ne bloque pas son compte.
  validate :username_characters, :username_distinct, if: -> { username.present? && username_changed? }
  before_save -> { self.username_skeleton = username.presence && Username.skeleton(username) }, if: :username_changed?
  # has_secure_password sans ses validations : on remet la confirmation, et la
  # présence du mot de passe quand on le définit (activation, réinitialisation).
  validates :password, length: { minimum: 8 }, confirmation: true, if: -> { password.present? }
  validates :password, presence: true, on: :password_change
  # L'équipe se choisit à l'activation ; les comptes plus anciens n'en ont pas encore.
  enum :team, Scoring::TEAMS.index_by(&:itself), prefix: true, validate: { allow_nil: true }
  validates :team, presence: true, on: :team_choice
  validate -> { errors.add(:team, :changed_too_soon, date: I18n.l(team_changeable_on, format: :visit)) }, if: -> { team_changed? && !team_changeable? }
  before_save -> { self.team_chosen_at = Time.current }, if: :team_changed?
  # bcrypt ignore tout ce qui suit le 72e octet.
  validate -> { errors.add(:password, :too_many_bytes) if password.to_s.bytesize > MAX_PASSWORD_BYTES }

  # Changer de mot de passe ferme toutes les connexions.
  after_update -> { user_sessions.delete_all }, if: :saved_change_to_password_digest?

  # Le sel du mot de passe est embarqué : le jeton ne sert plus une fois le mot de passe changé.
  generates_token_for :password_reset, expires_in: PASSWORD_RESET_DELAY do
    password_salt&.last(10)
  end
  generates_token_for :activation, expires_in: 24.hours do
    activated_at
  end

  scope :activated, -> { where.not(activated_at: nil) }
  scope :pending_activation, -> { where(activated_at: nil) }

  # Jamais activés depuis longtemps, sans aucun contenu. updated_at : une nouvelle
  # inscription avec la même adresse (SignUpJob) repousse l'échéance. Tout est dans le
  # WHERE, pour qu'un compte activé au même moment ne soit pas supprimé.
  scope :abandoned, -> {
    owned = [ Visit, Reaction, Restaurant ].map { |model| model.where(model.arel_table[:user_id].eq(arel_table[:id])).arel.exists.not }
    pending_activation.where(admin: false, updated_at: ...ACTIVATION_DELAY.ago).where(owned.reduce(:and))
  }

  # Forme de l'adresse seulement, sans consulter la base.
  def self.well_formed_email?(email)
    email = normalize_value_for(:email, email)
    email.length <= EMAIL_MAX_LENGTH && email.match?(URI::MailTo::EMAIL_REGEXP)
  end

  # Compte activé correspondant, ou nil. Un mot de passe est haché dans tous les cas
  # (authenticate_by) : le temps de réponse ne dit pas si le compte existe.
  def self.authenticate_activated(email:, password:)
    return if password.bytesize > MAX_PASSWORD_BYTES # comme un mot de passe vide, quel que soit le compte

    activated.authenticate_by(email: email, password: password)
  end

  def activated?
    activated_at.present?
  end

  # Premier choix, ou changement. Choisir la même équipe ne repousse pas l'échéance.
  def choose_team(team)
    with_lock do
      self.team = team
      save(context: :team_choice)
    end
  end

  # Le jour annoncé est permis en entier.
  def team_changeable?
    team_in_database.nil? || team_changeable_on <= Date.current
  end

  def team_changeable_on
    (team_chosen_at + TEAM_CHANGE_DELAY).to_date
  end

  private

  def username_characters
    errors.add(:username, :unacceptable) unless Username.acceptable?(username)
  end

  def username_distinct
    return if errors.include?(:username)

    if User.where.not(id: id).exists?(username_skeleton: Username.skeleton(username))
      errors.add(:username, :too_similar)
    end
  end
end
