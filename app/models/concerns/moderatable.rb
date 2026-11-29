# Contenu publié après validation par un admin (colonnes moderated et rejected_at,
# auteur dans user). En attente : ni validé ni refusé.
module Moderatable
  extend ActiveSupport::Concern

  included do
    scope :moderated, -> { where(moderated: true) }
    scope :pending_moderation, -> { where(moderated: false, rejected_at: nil) }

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

  # Identifie le contenu relu par un admin (change à chaque modification).
  def review_version
    updated_at.utc.iso8601(6)
  end
end
