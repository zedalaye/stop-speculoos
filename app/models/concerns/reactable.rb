# Contenu Moderatable auquel les comptes connectés peuvent réagir.
module Reactable
  extend ActiveSupport::Concern

  included do
    has_many :reactions, as: :reactable, dependent: :delete_all
  end

  # Uniquement s'il est publié, même pour son auteur et les admins.
  def accepts_reaction_from?(user)
    user.present? && published?
  end
end
