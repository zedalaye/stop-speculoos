# L'accueil : présentation, grand match, puis la galerie des photos. Filtres et pages dans
# l'adresse (paramètres team, served, region, page) : tout se lit et se partage sans JavaScript.
class HomeController < ApplicationController
  def index
    @grand_match = Scoreboard.global
    @gallery = Gallery.new(team: text_param(params[:team]), accompaniment: text_param(params[:served]), region: text_param(params[:region]), page: text_param(params[:page]))
  end
end
