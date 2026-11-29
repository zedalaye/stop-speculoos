class VisitsController < ApplicationController
  before_action :require_authentication, except: :show
  before_action :set_restaurant, only: [ :new, :create ]
  before_action :set_own_visit, only: [ :edit, :update, :destroy ]

  rate_limit to: 10, within: 1.hour, only: :create, by: -> { current_user.id }, with: :too_many_visits

  # « Mes visites », quel que soit leur état.
  def index
    @visits = current_user.visits.recent.includes(:restaurant, :user)
  end

  def show
    @visit = Visit.visible_to(current_user).find(params[:id])
  end

  def new
    @visit = current_user.visits.new(restaurant: @restaurant)
  end

  def create
    @visit = current_user.visits.new(visit_params.merge(restaurant: @restaurant))

    if @visit.save
      redirect_to @visit, status: :see_other, notice: t("visits.created_successfully")
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @visit.revise(visit_params)
      redirect_to @visit, status: :see_other, notice: t("visits.updated_successfully")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @visit.destroy!
    redirect_to visits_path, status: :see_other, notice: t("visits.deleted_successfully")
  end

  private

  def set_restaurant
    @restaurant = Restaurant.visible_to(current_user).open_to_visits.find(params[:restaurant_id])
  end

  # Seul l'auteur modifie ou supprime sa visite ; pour les autres, 404.
  def set_own_visit
    @visit = current_user.visits.find(params[:id])
  end

  def visit_params
    params.expect(visit: [ :has_speculoos, :comment ])
  end

  # Réaffiche le formulaire pour ne pas perdre la saisie.
  def too_many_visits
    @visit = current_user.visits.new(visit_params.merge(restaurant: @restaurant))
    flash.now[:alert] = t("visits.too_many")
    render :new, status: :too_many_requests
  end
end
