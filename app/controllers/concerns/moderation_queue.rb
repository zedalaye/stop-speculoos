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

  private

  # La décision porte sur le contenu affiché à l'admin : s'il a changé entre-temps,
  # elle est refusée et le contenu reste à relire. Le bloc peut aussi la refuser, avant
  # d'écrire quoi que ce soit, en rendant false ; sinon, la clé du message, ou rien.
  def moderate
    record = moderated_model.find(params[:id])

    done = record.with_lock do
      next false unless record.review_version == params[:version]

      result = yield record
      next false if result == false

      ModerationAction.record!(action_name, record, admin: current_user)
      result.is_a?(String) ? result : "done"
    end

    if done
      redirect_to queue_path, status: :see_other, notice: t("admin.#{controller_name}.#{action_name}.#{done}")
    else
      redirect_to queue_path, status: :see_other, alert: t("admin.#{controller_name}.changed")
    end
  end

  def queue_path
    { action: :index }
  end
end
