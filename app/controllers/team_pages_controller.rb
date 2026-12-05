# Page publique d'une équipe (/equipes/stop, /equipes/love), visible sans compte : sa mascotte,
# son slogan, ses points au grand match et « Rejoindre l'équipe ».
# Ni pseudo ni donnée personnelle : les points viennent de Scoreboard.global. L'équipe de l'adresse est
# contrôlée par la route.
class TeamPagesController < ApplicationController
  def show
    # Valeur de notre liste, jamais celle de l'adresse.
    @team = Scoring::TEAMS.find { |team| team == params[:team] } || raise(ActionController::RoutingError, "Not Found")
    @board = Scoreboard.global
  end

  private

  # Une page qu'on partage s'ouvre avec n'importe quel navigateur.
  def readable_by_any_browser?
    true
  end
end
