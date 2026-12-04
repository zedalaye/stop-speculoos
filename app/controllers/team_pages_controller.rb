# Page publique d'une équipe (/equipes/stop, /equipes/love), visible sans compte : sa mascotte,
# son slogan, sa note au grand match (seuil de personnes respecté) et « Rejoindre l'équipe ».
# Ni pseudo ni donnée personnelle : la note vient de Match.global. L'équipe de l'adresse est
# contrôlée par la route.
class TeamPagesController < ApplicationController
  def show
    # Valeur de notre liste, jamais celle de l'adresse.
    @team = Scoring::TEAMS.find { |team| team == params[:team] } || raise(ActionController::RoutingError, "Not Found")
    @match = Match.global
  end

  private

  # Une page qu'on partage s'ouvre avec n'importe quel navigateur.
  def readable_by_any_browser?
    true
  end
end
