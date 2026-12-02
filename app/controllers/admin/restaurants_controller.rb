module Admin
  class RestaurantsController < ApplicationController
    include ModerationQueue

    def index
      super
      @possible_duplicates = Restaurant.possible_duplicates(@records)
    end

    private

    def moderated_model
      Restaurant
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
