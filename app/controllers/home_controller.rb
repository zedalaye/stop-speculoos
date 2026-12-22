# L'accueil : présentation, grand match, puis la galerie des photos. Filtres et pages dans
# l'adresse (paramètres team, served, region, page) : tout se lit et se partage sans JavaScript.
class HomeController < ApplicationController
  # Par réseau, large : une salle ou un marché partagent souvent une connexion.
  rate_limit to: 300, within: 1.minute, only: :index, by: :client_network, with: :too_many_requests

  def index
    @grand_match = Scoreboard.global
    @gallery = Gallery.new(team: text_param(params[:team]), accompaniment: text_param(params[:served]), region: text_param(params[:region]), page: text_param(params[:page]))
  end
end
