class User < ApplicationRecord
  has_secure_password validations: false  # We'll handle password validation manually

  EMAIL_MAX_LENGTH = 254
  MAX_PASSWORD_BYTES = ActiveModel::SecurePassword::MAX_PASSWORD_LENGTH_ALLOWED
  PASSWORD_RESET_DELAY = 15.minutes
  ACTIVATION_DELAY = 30.days
  MINIMUM_AGE = 15 # demandé à l'inscription, sans date de naissance ni autre donnée
  TEAM_CHANGE_DELAY = 30.days

  # Suspendre ou supprimer le dernier admin laisserait le site sans modération.
  class LastAdminError < StandardError; end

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
  validate :username_characters, :username_available, :username_distinct, if: -> { username.present? && username_changed? }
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
  scope :not_suspended, -> { where(suspended_at: nil) }
  # Comptes utilisables : eux seuls se connectent et reçoivent des e-mails.
  scope :active, -> { activated.not_suspended }

  # Jamais activés depuis longtemps, sans aucun contenu. updated_at : une nouvelle
  # inscription avec la même adresse (SignUpJob) repousse l'échéance. Tout est dans le
  # WHERE, pour qu'un compte activé au même moment ne soit pas supprimé. Un compte suspendu
  # est gardé : supprimé, son adresse pourrait se réinscrire.
  scope :abandoned, -> {
    owned = [ Visit, Reaction, Restaurant ].map { |model| model.where(model.arel_table[:user_id].eq(arel_table[:id])).arel.exists.not }
    pending_activation.not_suspended.where(admin: false, updated_at: ...ACTIVATION_DELAY.ago).where(owned.reduce(:and))
  }

  # Forme de l'adresse seulement, sans consulter la base.
  def self.well_formed_email?(email)
    email = normalize_value_for(:email, email)
    email.length <= EMAIL_MAX_LENGTH && email.match?(URI::MailTo::EMAIL_REGEXP)
  end

  # Compte activé et non suspendu correspondant, ou nil. Un mot de passe est haché dans tous les cas
  # (authenticate_by) : le temps de réponse ne dit pas si le compte existe.
  def self.authenticate_activated(email:, password:)
    return if password.bytesize > MAX_PASSWORD_BYTES # comme un mot de passe vide, quel que soit le compte

    active.authenticate_by(email: email, password: password)
  end

  def activated?
    activated_at.present?
  end

  # Visites et restaurants qui attendent une décision. Toujours relu en base : le cache de
  # requêtes ignorerait ce qu'une autre requête vient d'envoyer.
  def pending_submissions_count
    self.class.uncached { visits.pending_moderation.count + restaurants.pending_moderation.count }
  end

  def suspended?
    suspended_at.present?
  end

  # Ferme le compte et ses connexions ; son contenu reste en place. Faux s'il est déjà
  # suspendu. Les admins sont verrouillés : deux suspensions simultanées ne peuvent pas
  # retirer les deux derniers. Sans validation : un ancien compte se suspend aussi.
  def suspend!
    transaction do
      admins = lock_after_admins
      next false if suspended?
      raise LastAdminError if admins == [ id ]

      update_columns(suspended_at: Time.current, updated_at: Time.current)
      user_sessions.delete_all
      true
    end
  end

  # Faux s'il n'est pas suspendu. Les connexions ouvertes pendant la suspension, sans effet
  # jusque-là, ne doivent pas en prendre un.
  def unsuspend!
    with_lock do
      next false unless suspended?

      update_columns(suspended_at: nil, updated_at: Time.current)
      user_sessions.delete_all
      true
    end
  end

  # Suppression demandée par le compte, qui redonne son mot de passe ; faux s'il n'est pas bon.
  # Vérifié d'abord sans rien verrouiller, puis sous verrou : il a pu changer entre-temps.
  def delete_account(password)
    return refuse_current_password unless password?(password)

    transaction do
      admins = lock_after_admins
      raise ActiveRecord::RecordNotFound if suspended? # à l'instant
      next refuse_current_password unless password?(password)

      destroy_account(admins)
    end
  end

  # Suppression par l'équipe, à la demande de la personne : même un compte suspendu.
  def delete_account!
    transaction { destroy_account(lock_after_admins) }
  end

  def last_admin?
    self.class.active.where(admin: true).ids == [ id ]
  end

  # Mot de passe de ce compte ; trop long, refusé comme à la connexion.
  def password?(password)
    password.bytesize <= MAX_PASSWORD_BYTES && !!authenticate(password)
  end

  # Nouveau mot de passe, contre l'actuel. Ferme toutes les connexions.
  def change_password(current:, password:, password_confirmation:)
    with_lock do
      raise ActiveRecord::RecordNotFound if suspended? # à l'instant
      next refuse_current_password unless password?(current)

      assign_attributes(password: password, password_confirmation: password_confirmation)
      save(context: :password_change)
    end
  end

  # Erreur à afficher quand le mot de passe actuel, redemandé, n'est pas le bon.
  def refuse_current_password
    errors.add(:password_challenge, :incorrect)
    false
  end

  # Remplace le pseudo par un pseudo neutre, choisi au hasard.
  def reset_username!
    with_lock do
      begin
        self.username = "membre-#{Array.new(6) { rand(2..9) }.join}"
      end until User.where.not(id: id).where(username: username).or(User.where(username_skeleton: Username.skeleton(username))).none?
      save!(validate: false)
    end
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

  # Verrouille les admins, toujours dans le même ordre, puis ce compte. Identifiants des admins.
  def lock_after_admins
    User.active.where(admin: true).order(:id).lock.ids.tap { lock! }
  end

  # Supprime le compte, ses visites et leurs photos, ses réactions et ses connexions, ou rien.
  # Les restaurants ajoutés et les signalements restent, sans auteur ; les fichiers des photos
  # sont supprimés ensuite, par PurgePhotoJob. Les admins étant verrouillés, une seule
  # suppression à la fois : deux comptes qui ont réagi l'un à l'autre ne se bloquent pas. Les
  # visites le sont de la plus récente à la plus ancienne, comme par Visit#replace_older_visits.
  def destroy_account(admins)
    raise LastAdminError if admins == [ id ]

    visits.order(created_at: :desc, id: :desc).lock.ids
    destroy!
  end

  def username_characters
    errors.add(:username, :unacceptable) unless Username.acceptable?(username)
  end

  def username_available
    errors.add(:username, :reserved) if Username.reserved?(username)
  end

  def username_distinct
    return if errors.include?(:username)

    if User.where.not(id: id).exists?(username_skeleton: Username.skeleton(username))
      errors.add(:username, :too_similar)
    end
  end
end
