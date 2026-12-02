module Admin
  class VisitsController < ApplicationController
    include ModerationQueue

    def index
      super
      @sharing_photos = Visit.sharing_photos(@records)
      @possible_duplicates = Restaurant.possible_duplicates(@records.select(&:with_new_restaurant?).map(&:restaurant).uniq)
    end

    # Une visite proposée avec son restaurant le valide aussi, dans la même transaction, et
    # chaque décision est journalisée. Le restaurant doit être celui affiché, encore en attente
    # (restaurant_version) ; verrouillé après la visite, comme partout. Refuser l'un sans l'autre
    # reste possible.
    def approve
      moderate do |visit|
        next visit.approve! unless visit.with_new_restaurant? || params[:restaurant_version]

        restaurant = visit.restaurant
        restaurant.lock!
        next false unless visit.with_new_restaurant? && restaurant.review_version == params[:restaurant_version]

        visit.approve!
        restaurant.approve!
        ModerationAction.record!("approve", restaurant, admin: current_user)
        "done_with_restaurant"
      end
    end

    private

    def moderated_model
      Visit
    end

    def included_associations
      [ :user, { restaurant: :user }, { photos_attachments: :blob } ]
    end
  end
end
