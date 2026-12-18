# Contenu publié après validation par un admin (colonnes moderated et rejected_at,
# auteur dans user). En attente : ni validé ni refusé.
module Moderatable
  extend ActiveSupport::Concern

  # Contenus en attente par compte, visites et restaurants ensemble.
  MAX_PENDING = 10

  included do
    scope :moderated, -> { where(moderated: true) }
    scope :pending_moderation, -> { where(moderated: false, rejected_at: nil) }

    # À tour de rôle : le plus ancien contenu de chaque auteur, puis le deuxième de chacun…
    # Personne ne retarde les autres en envoyant beaucoup.
    scope :in_turn, -> {
      by_author = Arel::Nodes::Window.new.partition(arel_table[:user_id]).order(arel_table[:created_at], arel_table[:id])
      order(Arel::Nodes::NamedFunction.new("ROW_NUMBER", []).over(by_author), :created_at, :id)
    }

    # Un contenu non validé n'est visible que de son auteur et des admins.
    scope :visible_to, ->(user) {
      if user.nil?
        published
      elsif user.admin?
        all
      else
        published.or(where(user: user))
      end
    }
  end

  class_methods do
    # Ce que tout le monde voit.
    def published
      moderated
    end
  end

  def published?
    moderated?
  end

  def status
    if moderated?
      :approved
    elsif rejected?
      :rejected
    else
      :pending
    end
  end

  def rejected?
    rejected_at.present?
  end

  def approve!
    update!(moderated: true, rejected_at: nil)
  end

  def reject!
    update!(moderated: false, rejected_at: Time.current)
  end

  # Un refus annulé par un admin : le contenu revient dans la file, à relire.
  def restore!
    update!(moderated: false, rejected_at: nil)
  end

  # Ce qui empêche l'auteur d'envoyer ce contenu en modération (clé d'erreur), ou nil. À
  # vérifier le compte de l'auteur étant verrouillé : des envois simultanés passeraient tous.
  def submission_refusal
    return if persisted? && status == :pending # déjà dans la file

    :queue_full if user.pending_submissions_count + pending_slots > MAX_PENDING
  end

  # Places que l'envoi prend dans la file.
  def pending_slots
    1
  end

  # Identifie le contenu relu par un admin (change à chaque modification).
  def review_version
    updated_at.utc.iso8601(6)
  end

  private

  # Avec les autres erreurs, pour tout dire en une fois.
  def refuse_submission(key, count: MAX_PENDING)
    validate
    errors.add(:base, key, count: count)
    false
  end
end
