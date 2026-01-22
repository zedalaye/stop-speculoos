class User < ApplicationRecord
  has_secure_password validations: false  # We'll handle password validation manually

  has_many :visits, dependent: :destroy
  has_many :reactions, dependent: :destroy
  has_many :visited_restaurants, through: :visits, source: :restaurant

  validates :email, presence: true, uniqueness: { case_sensitive: false }, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :username, presence: true, uniqueness: { case_sensitive: false }, length: { minimum: 3, maximum: 20 }
  validates :password, length: { minimum: 8 }, if: -> { password.present? }

  normalizes :email, with: ->(email) { email.strip.downcase }
  normalizes :username, with: ->(username) { username.strip.downcase }

  generates_token_for :password_reset, expires_in: 15.minutes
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
