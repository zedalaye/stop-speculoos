# Réaction d'une personne à une visite ou à un restaurant publié : un emoji, un seul.
class Reaction < ApplicationRecord
  belongs_to :reactable, polymorphic: true
  belongs_to :user

  # Nom de chaque emoji, pour les libellés (reactions.emojis).
  EMOJIS = {
    "👍" => :thumbs_up, "❤️" => :heart, "😄" => :laugh, "😮" => :surprise, "😢" => :sadness
  }.freeze
  ALLOWED_EMOJIS = EMOJIS.keys.freeze

  validates :emoji, presence: true, inclusion: { in: ALLOWED_EMOJIS }
  validates :user_id, uniqueness: { scope: [ :reactable_type, :reactable_id ] }

  # Visite ou restaurant disparu sans ses réactions : effacé sans callbacks, ou au moment
  # même où quelqu'un réagissait (config/recurring.yml).
  scope :orphaned, -> {
    [ Visit, Restaurant ].map { |model| where(reactable_type: model.polymorphic_name).where.not(reactable_id: model.select(:id)) }.reduce(:or)
  }

  # Ajoute la réaction, ou remplace la précédente. Une seule instruction, sur l'index
  # unique : deux demandes simultanées ne font ni doublon ni erreur. Introuvable si le compte
  # vient d'être supprimé.
  def self.set(reactable, user, emoji)
    raise ArgumentError, "emoji non autorisé" unless ALLOWED_EMOJIS.include?(emoji)

    upsert({ reactable_type: reactable.class.polymorphic_name, reactable_id: reactable.id, user_id: user.id, emoji: emoji },
      unique_by: :index_reactions_on_reactable_and_user, update_only: :emoji)
  rescue ActiveRecord::InvalidForeignKey
    raise ActiveRecord::RecordNotFound
  end

  # Retire la réaction si c'est encore celle que la personne voyait.
  def self.unset(reactable, user, emoji)
    where(reactable: reactable, user: user, emoji: emoji).delete_all
  end
end
