class RestaurantsController < ApplicationController
  before_action :require_authentication, only: [ :new, :create ]

  rate_limit to: 10, within: 1.hour, only: :create, by: -> { current_user.id }, with: :too_many_requests

  def index
    # Pour l'instant, afficher tous les restaurants (même non modérés) pour le dev
    # En production, on affichera uniquement les modérés
    @restaurants = Restaurant.all.order(created_at: :desc)

    respond_to do |format|
      format.html
      format.json do
        render json: @restaurants.map { |r|
          {
            id: r.id,
            name: r.name,
            address: r.address,
            latitude: r.latitude,
            longitude: r.longitude,
            marker_color: r.marker_color,
            speculoos_free_percentage: r.speculoos_free_percentage
          }
        }
      end
    end
  end

  def show
    # Comme l'index, la fiche s'affiche même si le restaurant n'est pas modéré.
    @restaurant = Restaurant.find(params[:id])
    @statistics = @restaurant.visit_statistics
    @visits = @restaurant.visits.moderated.recent.includes(:user)
  end

  def new
    @restaurant = Restaurant.new
  end

  def create
    @restaurant = Restaurant.new(restaurant_params)

    if @restaurant.save
      respond_to do |format|
        format.html { redirect_to restaurants_path, notice: t("restaurants.created_successfully") }
        format.turbo_stream
      end
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  def restaurant_params
    params.require(:restaurant).permit(:name, :address, :latitude, :longitude)
  end
end
