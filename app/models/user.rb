class User < ApplicationRecord
  has_secure_password validations: false  # We'll handle password validation manually

  has_many :visits, dependent: :destroy
  has_many :reactions, dependent: :destroy
  has_many :visited_restaurants, through: :visits, source: :restaurant

  validates :email, presence: true, uniqueness: { case_sensitive: false }, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :username, presence: true, uniqueness: { case_sensitive: false }, length: { minimum: 3, maximum: 20 }
  # has_secure_password sans ses validations : on remet la confirmation, et la
  # présence du mot de passe quand on le définit (activation, réinitialisation).
  validates :password, length: { minimum: 8 }, confirmation: true, if: -> { password.present? }
  validates :password, presence: true, on: :password_change

  normalizes :email, with: ->(email) { email.strip.downcase }
  normalizes :username, with: ->(username) { username.strip.downcase }

  # Le sel du mot de passe est embarqué : le jeton ne sert plus une fois le mot de passe changé.
  generates_token_for :password_reset, expires_in: 15.minutes do
    password_salt&.last(10)
  end
  generates_token_for :activation, expires_in: 24.hours do
    activated_at
  end

  scope :activated, -> { where.not(activated_at: nil) }
  scope :pending_activation, -> { where(activated_at: nil) }

  def activated?
    activated_at.present?
  end

  def activate!
    update!(activated_at: Time.current)
  end
end
