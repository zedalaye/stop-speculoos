# Équipe, sur « Mon compte » : premier choix pour les comptes d'avant les équipes, puis changement.
class TeamsController < ApplicationController
  before_action :require_authentication

  def update
    if current_user.choose_team(params.expect(user: [ :team ])[:team])
      redirect_to session.delete(:return_to) || account_path, status: :see_other, notice: t("teams.chosen", team: t("teams.names.#{current_user.team}"))
    else
      render "accounts/show", status: :unprocessable_entity
    end
  end
end
