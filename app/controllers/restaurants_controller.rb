class RestaurantsController < ApplicationController
  def index
    # Pour l'instant, afficher tous les restaurants (même non modérés) pour le dev
    # En production, on affichera uniquement les modérés
    @restaurants = Restaurant.all.order(created_at: :desc)
  end
end
