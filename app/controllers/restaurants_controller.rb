class RestaurantsController < ApplicationController
  include JoinableRestaurants

  # Appelées par le formulaire de visite (JSON) : sans connexion, 401, que le formulaire explique.
  before_action :require_signed_in_json, only: [ :place, :nearby ]

  # Par réseau, larges : une salle ou un marché partagent souvent une connexion. La liste et la
  # zone de la carte (qui change à chaque déplacement) comptent ensemble, dans tous les formats.
  rate_limit name: "index", to: 300, within: 1.minute, only: :index, by: :client_network, with: -> { request.format.html? ? too_many_requests : head(:too_many_requests) }
  rate_limit name: "show", to: 300, within: 1.minute, only: :show, by: :client_network, with: :too_many_requests
  rate_limit to: 60, within: 10.minutes, only: :place, by: -> { current_user.id }, with: -> { head :too_many_requests }, name: "place"
  rate_limit to: 20, within: 10.minutes, only: :nearby, by: -> { current_user.id }, with: -> { head :too_many_requests }, name: "nearby"

  # Une page de liste ou une zone de carte : les mêmes filtres (q, region, biscuit). Sans
  # JavaScript, la liste et ses filtres suffisent. La zone (south, west, north, east) est
  # obligatoire pour le JSON : jamais tous les restaurants d'un coup.
  def index
    @list = RestaurantList.new(query: text_param(params[:q]), region: text_param(params[:region]), biscuit: text_param(params[:biscuit]), page: text_param(params[:page]))

    respond_to do |format|
      format.html
      format.json do
        zone = RestaurantList::Zone.parse(south: params[:south], west: params[:west], north: params[:north], east: params[:east])
        next head :bad_request unless zone

        shown = @list.zone(zone)
        render json: {
          restaurants: shown.restaurants.map { |r|
            { id: r.id, name: r.name, address: r.address, latitude: r.latitude.to_f, longitude: r.longitude.to_f, biscuit: (helpers.biscuit_summary(shown.biscuits[r.id]) if r.published?) }
          },
          clusters: shown.clusters
        }
      end
    end
  end

  def show
    @restaurant = Restaurant.visible_to(current_user).find(params[:id])
    if @restaurant.published?
      @biscuit = Visit.latest_biscuits([ @restaurant.id ])[@restaurant.id]
      @review = RestaurantReview.for(@restaurant)
    end
    @visits = @restaurant.visits.moderated.visible_to(current_user).recent.includes(:user, photos_attachments: :blob)
    @tally = Reaction::Tally.new([ @restaurant, *@visits ], current_user)
  end

  # Le lieu choisi dans les suggestions de Google est-il déjà dans l'app ? Publié, ou en attente
  # (même d'un autre compte : Restaurant#choosable_by? avec le lieu), à la position reçue (comme
  # Visit#submit) ; sinon 404, sans dire pourquoi. Celui d'un autre compte devient choisissable
  # pour ce compte (JoinableRestaurants), sans rien dire de son auteur ni donner son nom et son
  # adresse, pas encore relus : le formulaire montre ceux de Google, qu'il a déjà. En POST : ni la position
  # ni l'identifiant ne sont dans l'adresse demandée.
  def place
    google_place_id = text_param(params[:google_place_id])
    restaurant = Restaurant.open_to_visits.where.not(google_place_id: nil).find_by!(google_place_id: google_place_id)
    position = Restaurant.new(latitude: Float(text_param(params[:latitude]), exception: false), longitude: Float(text_param(params[:longitude]), exception: false))
    raise ActiveRecord::RecordNotFound unless restaurant.choosable_by?(current_user, google_place_id: google_place_id) && restaurant.near?(position)

    allow_joining(restaurant) unless Restaurant.choosable_by(current_user).exists?(restaurant.id)
    shown = restaurant.readable_by?(current_user) ? { name: restaurant.name, address: restaurant.address } : {}
    render json: { **shown, url: new_restaurant_visit_path(restaurant) }
  end

  # Les restaurants autour de la position envoyée par le formulaire de visite (POST : elle n'est
  # jamais dans l'adresse, donc dans aucun journal ; ses paramètres sont filtrés). Arrondie, utilisée
  # le temps de la requête, jamais enregistrée. Position invalide : 400 ; trop imprécise : 422.
  def nearby
    search = NearbyRestaurants.parse(latitude: params[:latitude], longitude: params[:longitude], accuracy: params[:accuracy])
    return head :bad_request unless search
    # Code à part : un 422 sans lui vient d'ailleurs (jeton du formulaire périmé).
    return render json: { error: "imprecise" }, status: :unprocessable_entity if search.imprecise?

    render json: {
      restaurants: search.for(current_user).map { |found|
        restaurant = found.restaurant
        { name: restaurant.name, address: restaurant.address, distance: helpers.nearby_distance(found.distance),
          pending: !restaurant.published?, url: new_restaurant_visit_path(restaurant) }
      }
    }
  end

  private

  def require_signed_in_json
    head :unauthorized unless user_signed_in?
  end
end
