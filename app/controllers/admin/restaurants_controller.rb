module Admin
  class RestaurantsController < ApplicationController
    include ModerationQueue

    def index
      super
      @possible_duplicates = Restaurant.possible_duplicates(@records)
      @pending_visits = Visit.pending_by_restaurant(@records.map(&:id))
    end

    # Refuser un restaurant refuse aussi les visites en attente du compte qui l'a ajouté, dans la
    # même transaction ; chaque décision est journalisée. Celles des autres restent en attente, à
    # déplacer depuis la file des visites. Ce sont celles que l'admin a vues (pending_visits,
    # leurs identifiants) : une visite rattachée depuis l'affichage arrête tout.
    def reject
      moderate do |restaurant|
        visits = pending_visits(restaurant).to_a
        next :visits_changed unless visits.map(&:id).sort.join(",") == text_param(params[:pending_visits])

        refused, kept = visits.partition(&:by_restaurant_author?)
        restaurant.reject!
        refused.each do |visit|
          visit.reject!
          ModerationAction.record!("reject", visit, admin: current_user)
        end
        next "done_with_kept_visits" if kept.any?

        refused.any? ? "done_with_visits" : "done"
      end
    end

    # Choix du restaurant avec lequel fusionner : proposés (doublons possibles, proches), puis
    # recherche (q).
    def merge_targets
      @restaurant = Restaurant.find(params[:id])
      @visits_count = @restaurant.visits.count
      @targets = MoveTargets.new(@restaurant, query: text_param(params[:q]))
    end

    # Toutes ses visites vont dans l'autre restaurant, puis il est supprimé.
    def merge
      restaurant = Restaurant.find(params[:id])
      target = Restaurant.find(params[:restaurant_id])
      mover = VisitMove.new(target, admin: current_user)
      result = mover.merge(restaurant, version: text_param(params[:version]))
      return redirect_to(return_path, status: :see_other, notice: t("admin.restaurants.merge.done", restaurant: target.name)) if result == :done

      alert = result == :conflict ? helpers.move_conflicts(mover.conflicts, target) : t("admin.restaurants.merge.#{result}")
      redirect_to merge_admin_restaurant_path(restaurant, from: params[:from].presence), status: :see_other, alert: alert
    end

    private

    def moderated_model
      Restaurant
    end

    # Les visites avant leur restaurant, comme pour leur validation.
    def lock_before(restaurant)
      pending_visits(restaurant).load if action_name == "reject"
    end

    def pending_visits(restaurant)
      restaurant.visits.pending_moderation.order(:id).lock
    end

    def included_associations
      [ :user ]
    end

    # Décidé depuis la file des visites, avec la visite qui l'a proposé : on y revient.
    def queue_path
      params[:from] == "visits" ? admin_visits_path : super
    end

    # Une fusion demandée depuis la file des visites y revient aussi.
    def return_path
      params[:from] == "visits" ? admin_visits_path : super
    end
  end
end
