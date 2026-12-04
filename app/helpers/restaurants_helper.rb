module RestaurantsHelper
  def openstreetmap_url(restaurant)
    position = { mlat: restaurant.latitude, mlon: restaurant.longitude }
    "https://www.openstreetmap.org/?#{position.to_query}#map=18/#{restaurant.latitude}/#{restaurant.longitude}"
  end

  # Nom du restaurant d'une visite, avec un lien si la personne peut voir la fiche.
  def visit_restaurant_link(visit)
    visible = Restaurant.visible_to(current_user).exists?(visit.restaurant_id)
    link_to_if visible, visit.restaurant.name, visit.restaurant, class: "hover:text-indigo-600"
  end

  # Régions proposées par les filtres de la page : [ nom, clé ], par ordre alphabétique.
  def restaurant_regions(list)
    list.regions.map { |key| [ t("regions.#{key}"), key ] }.sort_by { |name, _| I18n.transliterate(name).downcase }
  end

  # Distance d'un restaurant proche, arrondie aux 10 mètres (NearbyRestaurants.rounded).
  def nearby_distance(meters)
    rounded = NearbyRestaurants.rounded(meters)
    rounded.zero? ? t("visits.nearby.very_close") : t("visits.nearby.distance", distance: rounded)
  end
end
