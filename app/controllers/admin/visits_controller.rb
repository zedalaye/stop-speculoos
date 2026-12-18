module Admin
  class VisitsController < ApplicationController
    include ModerationQueue

    # Les visites d'un même restaurant non publié ensemble, à la place de la première (à tour de
    # rôle) : celles rattachées à un restaurant en attente suivent celle qui l'a proposé. Les
    # autres gardent leur tour.
    def index
      super
      @records = @records.to_a.group_by { |visit| visit.restaurant.published? ? [ :visit, visit.id ] : [ :restaurant, visit.restaurant_id ] }.values.flat_map { |visits| visits.sort_by { |visit| [ visit.created_at, visit.id ] } }
      @sharing_photos = Visit.sharing_photos(@records)
      new_restaurants = @records.select(&:with_new_restaurant?).map(&:restaurant).uniq
      @possible_duplicates = Restaurant.possible_duplicates(new_restaurants)
      @pending_visits = Visit.pending_by_restaurant(new_restaurants.map(&:id))
    end

    # Une visite proposée avec son restaurant le valide aussi, dans la même transaction, et
    # chaque décision est journalisée. Le restaurant doit être celui affiché, encore en attente
    # (restaurant_version) ; verrouillé après la visite, comme partout. Refuser l'un sans l'autre
    # reste possible. La visite d'un restaurant refusé ne se valide pas.
    def approve
      moderate do |visit|
        restaurant = visit.restaurant
        restaurant.lock!
        next :rejected_restaurant if restaurant.rejected?
        next visit.approve! unless visit.with_new_restaurant? || params[:restaurant_version]
        next false unless visit.with_new_restaurant? && restaurant.review_version == params[:restaurant_version]

        visit.approve!
        restaurant.approve!
        ModerationAction.record!("approve", restaurant, admin: current_user)
        "done_with_restaurant"
      end
    end

    # La visite d'un restaurant refusé se déplace d'abord, ou attend que son restaurant revienne.
    def restore
      moderate do |visit|
        next :not_rejected unless visit.rejected?
        next :restaurant_still_rejected if visit.restaurant.lock!.rejected?

        visit.restore!
      end
    end

    # Choix du restaurant d'arrivée : proposés (doublons possibles, proches), puis recherche (q).
    def move_targets
      @visit = Visit.includes(:user, :restaurant).find(params[:id])
      @targets = MoveTargets.new(@visit.restaurant, query: text_param(params[:q]))
    end

    def move
      visit = Visit.find(params[:id])
      target = Restaurant.find(params[:restaurant_id])
      mover = VisitMove.new(target, admin: current_user)
      result = mover.move(visit, version: text_param(params[:version]))
      return redirect_to(return_path, status: :see_other, notice: t("admin.visits.move.done", restaurant: target.name)) if result == :done

      alert = result == :conflict ? helpers.move_conflicts(mover.conflicts, target) : t("admin.visits.move.#{result}")
      redirect_to move_admin_visit_path(visit, from: params[:from].presence), status: :see_other, alert: alert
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
