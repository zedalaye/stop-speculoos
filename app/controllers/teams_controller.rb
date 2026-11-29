# « Mon équipe » : premier choix pour les comptes d'avant les équipes, puis changement.
class TeamsController < ApplicationController
  before_action :require_authentication

  def show
  end

  def update
    if current_user.choose_team(params.expect(user: [ :team ])[:team])
      redirect_to session.delete(:return_to) || team_path, status: :see_other, notice: t("teams.chosen", team: t("teams.names.#{current_user.team}"))
    else
      render :show, status: :unprocessable_entity
    end
  end
end
