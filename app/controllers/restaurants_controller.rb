class RestaurantsController < ApplicationController
  before_action :require_authentication, only: [ :new, :create ]

  rate_limit to: 10, within: 1.hour, only: :create, by: -> { current_user.id }, with: :too_many_requests

  def index
    @restaurants = Restaurant.visible_to(current_user).order(created_at: :desc)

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
    @restaurant = Restaurant.visible_to(current_user).find(params[:id])
    @statistics = @restaurant.visit_statistics
    @visits = @restaurant.visits.moderated.visible_to(current_user).recent.includes(:user, photos_attachments: :blob)
    @tally = Reaction::Tally.new([ @restaurant, *@visits ], current_user)
  end

  def new
    @restaurant = Restaurant.new
  end

  def create
    @restaurant = current_user.restaurants.new(restaurant_params)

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
