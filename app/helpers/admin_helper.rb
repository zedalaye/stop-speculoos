module AdminHelper
  # Auteur d'une visite, en peu de mots : pseudo, ou « sans compte ».
  def admin_visit_author(visit)
    visit.guest? ? t("admin.visits.guest_short") : visit.user.username
  end

  # Identifiants des visites en attente qu'un refus du restaurant emporterait : envoyés avec le
  # refus, qui n'emporte que celles-là (Admin::RestaurantsController#reject).
  def pending_visit_ids(visits)
    visits.map(&:id).sort.join(",")
  end

  # Confirmation du refus d'un restaurant, qui nomme ses visites en attente ; nil sans visite.
  def restaurant_reject_confirm(visits)
    return if visits.empty?

    t("admin.restaurants.reject.confirm", count: visits.size, authors: visits.map { |visit| admin_visit_author(visit) }.to_sentence)
  end

  # Pourquoi un déplacement n'a pas eu lieu : les comptes qui ont déjà une visite ce jour-là
  # dans le restaurant d'arrivée.
  def move_conflicts(visits, target)
    days = visits.map { |visit| t("admin.move.conflict_day", username: admin_visit_author(visit), date: l(visit.visited_on, format: :visit)) }
    t("admin.move.conflict", count: visits.size, visits: days.to_sentence, restaurant: target.name)
  end

  # Distance entre deux restaurants, pour choisir où déplacer des visites.
  def admin_distance(meters)
    meters < 1000 ? t("admin.move.meters", distance: NearbyRestaurants.rounded(meters)) : t("admin.move.kilometers", distance: number_with_precision(meters / 1000.0, precision: 1))
  end
end
