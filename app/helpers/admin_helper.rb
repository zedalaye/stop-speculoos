module AdminHelper
  # Auteur d'une visite, en peu de mots : pseudo, ou « sans compte ».
  def admin_visit_author(visit)
    visit.guest? ? t("admin.visits.guest_short") : visit.user.username
  end

  # Identifiants des visites en attente du restaurant, telles qu'affichées : envoyés avec le
  # refus, qui n'a pas lieu si elles ont changé (Admin::RestaurantsController#reject).
  def pending_visit_ids(visits)
    visits.map(&:id).sort.join(",")
  end

  # Confirmation du refus d'un restaurant : ses visites en attente refusées avec lui, et celles
  # des autres comptes, qui restent en attente ; nil sans visite.
  def restaurant_reject_confirm(visits)
    return if visits.empty?

    refused, kept = visits.partition(&:by_restaurant_author?)
    { confirm: refused, confirm_kept: kept }.filter_map do |key, concerned|
      t("admin.restaurants.reject.#{key}", count: concerned.size, authors: concerned.map { |visit| admin_visit_author(visit) }.uniq.to_sentence) if concerned.any?
    end.join(" ")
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
