module Admin
  # File de modération des visites.
  class VisitsController < ApplicationController
    PAGE_SIZE = 50

    before_action :require_admin

    def index
      pending = Visit.pending_moderation
      @pending_count = pending.count
      @visits = pending.order(:created_at, :id).limit(PAGE_SIZE).includes(:user, :restaurant)
    end

    def approve
      moderate(&:approve!)
    end

    def reject
      moderate(&:reject!)
    end

    private

    # La décision porte sur le contenu affiché à l'admin : si l'auteur a modifié la
    # visite entre-temps, elle est refusée et la visite reste à relire.
    def moderate
      visit = Visit.find(params[:id])

      visit.with_lock do
        if visit.review_version == params[:version]
          yield visit
          redirect_to admin_visits_path, status: :see_other, notice: t("admin.visits.#{action_name}.done")
        else
          redirect_to admin_visits_path, status: :see_other, alert: t("admin.visits.changed")
        end
      end
    end
  end
end
