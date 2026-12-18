# Restaurants en attente d'un autre compte auxquels ce compte peut rattacher sa visite : il a
# choisi leur lieu chez Google, à leur position (RestaurantsController#place). Retenus dans la
# session, effacée à la connexion et à la déconnexion, jamais dans une adresse : le lieu dirait
# où est la personne. Ils restent introuvables par la recherche, les listes et la carte.
module JoinableRestaurants
  extend ActiveSupport::Concern

  MAX_JOINABLE = 10

  private

  def allow_joining(restaurant)
    session[:joinable_restaurants] = (joinable_restaurant_ids - [ restaurant.id ]).last(MAX_JOINABLE - 1) + [ restaurant.id ]
  end

  # Le restaurant, s'il est encore en attente et que ce compte a choisi son lieu ; sinon nil.
  def joinable_restaurant(id)
    return unless user_signed_in? && joinable_restaurant_ids.include?(id.to_i)

    restaurant = Restaurant.pending_moderation.find_by(id: id.to_i)
    restaurant if restaurant&.choosable_by?(current_user, google_place_id: restaurant.google_place_id)
  end

  def joinable_restaurant_ids
    Array(session[:joinable_restaurants]).grep(Integer)
  end
end
