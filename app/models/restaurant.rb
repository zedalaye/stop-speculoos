class Restaurant < ApplicationRecord
  include Moderatable
  include Reactable

  belongs_to :user, optional: true # auteur ; inconnu pour les plus anciens
  has_many :visits, dependent: :destroy

  validates :name, presence: true, length: { minimum: 2, maximum: 100 }
  validates :address, presence: true, length: { maximum: 255 }
  validates :latitude, presence: true, numericality: { in: -90..90 }
  validates :longitude, presence: true, numericality: { in: -180..180 }

  # On n'ajoute pas de visite à un restaurant refusé.
  scope :open_to_visits, -> { where(rejected_at: nil) }

  # Enregistre un restaurant proposé par un compte.
  def submit
    user.with_lock do
      refusal = submission_refusal
      refusal ? refuse_submission(refusal) : save
    end
  end
end
