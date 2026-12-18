# File de modération d'un modèle Moderatable. Le contrôleur définit moderated_model ;
# les textes sont dans admin.<contrôleur>.
module ModerationQueue
  extend ActiveSupport::Concern

  PAGE_SIZE = 50

  included do
    before_action :require_admin
  end

  def index
    pending = moderated_model.pending_moderation
    @pending_count = pending.count
    @records = pending.in_turn.limit(PAGE_SIZE).includes(*included_associations)
  end

  def approve
    moderate(&:approve!)
  end

  def reject
    moderate(&:reject!)
  end

  # Un refus annulé, depuis la liste des refusés : le contenu revient dans la file.
  def restore
    moderate do |record|
      next :not_rejected unless record.rejected?

      record.restore!
    end
  end

  private

  # La décision porte sur le contenu affiché à l'admin : s'il a changé entre-temps,
  # elle est refusée et le contenu reste à relire. Le bloc peut aussi la refuser, avant
  # d'écrire quoi que ce soit, en rendant false, ou un symbole (clé du message d'alerte) ;
  # sinon, la clé du message, ou rien. Les visites se verrouillent avant leur restaurant.
  def moderate
    record = moderated_model.find(params[:id])

    done = record.transaction do
      lock_before(record)
      record.lock!
      next false unless record.review_version == params[:version]

      result = yield record
      next result if result == false || result.is_a?(Symbol)

      ModerationAction.record!(action_name, record, admin: current_user)
      result.is_a?(String) ? result : "done"
    end

    if done.is_a?(String)
      redirect_to queue_path, status: :see_other, notice: t("admin.#{controller_name}.#{action_name}.#{done}")
    else
      redirect_to queue_path, status: :see_other, alert: t("admin.#{controller_name}.#{done || "changed"}")
    end
  end

  # Ce qui doit être verrouillé avant le contenu, dans la même transaction.
  def lock_before(record)
  end

  def queue_path
    action_name == "restore" ? admin_rejected_path : { action: :index }
  end

  # Après un déplacement ou une fusion : la page d'où l'admin est venu.
  def return_path
    params[:from] == "rejected" ? admin_rejected_path : { action: :index }
  end
end
