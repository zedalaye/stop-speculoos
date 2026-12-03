module Admin
  class RestaurantsController < ApplicationController
    include ModerationQueue

    def index
      super
      @possible_duplicates = Restaurant.possible_duplicates(@records)
    end

    # Refuser un restaurant refuse aussi ses visites en attente, dans la même transaction ;
    # chaque décision est journalisée.
    def reject
      moderate do |restaurant|
        restaurant.reject!
        visits = pending_visits(restaurant).to_a
        visits.each do |visit|
          visit.reject!
          ModerationAction.record!("reject", visit, admin: current_user)
        end
        visits.any? ? "done_with_visits" : "done"
      end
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
  end
end
