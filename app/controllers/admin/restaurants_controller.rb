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
  end
end
