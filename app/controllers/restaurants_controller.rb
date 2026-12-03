class RestaurantsController < ApplicationController
  before_action :require_authentication, only: :place

  rate_limit to: 60, within: 10.minutes, only: :place, by: -> { current_user.id }, with: -> { head :too_many_requests }, name: "place"

  def index
    @restaurants = Restaurant.visible_to(current_user).order(created_at: :desc)
    @matches = Match.for(@restaurants)

    respond_to do |format|
      format.html { @grand_match = Match.global }
      format.json do
        render json: @restaurants.map { |r|
          {
            id: r.id,
            name: r.name,
            address: r.address,
            latitude: r.latitude,
            longitude: r.longitude,
            match: helpers.match_summary(@matches[r.id])
          }
        }
      end
    end
  end

  def show
    @restaurant = Restaurant.visible_to(current_user).find(params[:id])
    @match = Match.for([ @restaurant ])[@restaurant.id]
    @strong_points = StrongPoints.for([ @restaurant ]).fetch(@restaurant.id, [])
    @visits = @restaurant.visits.moderated.visible_to(current_user).recent.includes(:user, photos_attachments: :blob)
    @tally = Reaction::Tally.new([ @restaurant, *@visits ], current_user)
  end

  # Le lieu choisi dans les suggestions de Google est-il déjà dans l'app ? Seulement parmi les
  # restaurants auxquels le compte peut ajouter une visite, à la position reçue (comme
  # Visit#submit) ; sinon 404, sans dire pourquoi.
  def place
    restaurant = Restaurant.choosable_by(current_user).where.not(google_place_id: nil).find_by!(google_place_id: text_param(params[:google_place_id]))
    position = Restaurant.new(latitude: Float(text_param(params[:latitude]), exception: false), longitude: Float(text_param(params[:longitude]), exception: false))
    raise ActiveRecord::RecordNotFound unless restaurant.near?(position)

    render json: { name: restaurant.name, address: restaurant.address, url: new_restaurant_visit_path(restaurant) }
  end
end
