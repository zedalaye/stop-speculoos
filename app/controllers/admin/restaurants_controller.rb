module Admin
  class RestaurantsController < ApplicationController
    include ModerationQueue

    private

    def moderated_model
      Restaurant
    end

    def included_associations
      [ :user ]
    end
  end
end
