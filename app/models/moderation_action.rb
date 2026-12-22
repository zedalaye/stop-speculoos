# Journal des décisions d'admin : qui, quoi, sur quel objet, quand. Aucun texte libre, jamais
# modifié, effacé au bout d'un an (config/recurring.yml). Ni admin_id ni subject_id ne sont des
# clés étrangères : le journal survit à la suppression d'un compte ou d'un contenu.
class ModerationAction < ApplicationRecord
  RETENTION = 1.year

  # approve, reject, restore (refus annulé) : visite ou restaurant. move : visite déplacée vers
  # un autre restaurant (le sien, ensuite). merge : restaurant en double, supprimé après le
  # déplacement de ses visites. keep_photo, remove_photo : visite de la photo. Les autres :
  # compte, par une tâche lancée sur le serveur (sans admin).
  ACTIONS = %w[approve reject restore move merge keep_photo remove_photo grant revoke suspend unsuspend reset_username delete_account].freeze

  belongs_to :admin, class_name: "User", optional: true
  belongs_to :subject, polymorphic: true, optional: true

  validates :action, inclusion: { in: ACTIONS }
  validates :subject_type, :subject_id, presence: true

  # Une décision peut changer les points des équipes : ils sont recalculés à la prochaine page.
  after_create_commit -> { Scoreboard.forget_global }

  scope :expired, -> { where(created_at: ...RETENTION.ago) }

  # À appeler dans la transaction de la décision.
  def self.record!(action, subject, admin: nil)
    create!(action: action, subject: subject, admin: admin)
  end

  def readonly?
    persisted?
  end
end
