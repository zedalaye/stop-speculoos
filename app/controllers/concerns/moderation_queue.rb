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
    @records = pending.order(:created_at, :id).limit(PAGE_SIZE).includes(*included_associations)
  end

  def approve
    moderate(&:approve!)
  end

  def reject
    moderate(&:reject!)
  end

  private

  # La décision porte sur le contenu affiché à l'admin : s'il a changé entre-temps,
  # elle est refusée et le contenu reste à relire.
  def moderate
    record = moderated_model.find(params[:id])

    record.with_lock do
      if record.review_version == params[:version]
        yield record
        ModerationAction.record!(action_name, record, admin: current_user)
        redirect_to({ action: :index }, status: :see_other, notice: t("admin.#{controller_name}.#{action_name}.done"))
      else
        redirect_to({ action: :index }, status: :see_other, alert: t("admin.#{controller_name}.changed"))
      end
    end
  end
end
