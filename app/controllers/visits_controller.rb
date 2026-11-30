class VisitsController < ApplicationController
  before_action :require_authentication, except: :show
  before_action :set_restaurant, only: [ :new, :create ]
  before_action :require_team, only: [ :new, :create ]
  before_action :set_own_visit, only: [ :edit, :update, :destroy ]

  helper_method :removed_photo_ids

  rate_limit to: 10, within: 1.hour, only: :create, by: -> { current_user.id }, with: :too_many_visits
  rate_limit to: 20, within: 1.hour, only: :update, by: -> { current_user.id }, with: :too_many_changes, name: "update"

  # « Mes visites », quel que soit leur état.
  def index
    @visits = current_user.visits.recent.includes(:restaurant, :user, photos_attachments: :blob)
    @tally = Reaction::Tally.new(@visits, current_user)
  end

  def show
    @visit = Visit.visible_to(current_user).find(params[:id])
    @tally = Reaction::Tally.new(@visit, current_user)
  end

  def new
    @visit = current_user.visits.new(restaurant: @restaurant)
  end

  def create
    @visit = current_user.visits.new(visit_params.merge(restaurant: @restaurant))

    if @visit.submit(new_photos: new_photos)
      redirect_to @visit, status: :see_other, notice: t("visits.created_successfully")
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @visit.revise(visit_params, new_photos: new_photos, removed_photo_ids: removed_photo_ids)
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

  # Les comptes d'avant les équipes choisissent la leur avant leur prochaine visite.
  def require_team
    return if current_user.team

    session[:return_to] = new_restaurant_visit_path(@restaurant)
    redirect_to account_path, status: :see_other, alert: t("teams.required")
  end

  # Seul l'auteur modifie ou supprime sa visite ; pour les autres, 404.
  def set_own_visit
    @visit = current_user.visits.find(params[:id])
  end

  def visit_params
    params.expect(visit: [ :accompaniment, :accompaniment_rating, *Scoring::QUESTIONS, :comment ])
  end

  # Fichiers envoyés avec le formulaire, et rien d'autre : ni identifiant de blob, ni champ vide.
  def new_photos
    Array(params.require(:visit)[:new_photos]).grep(ActionDispatch::Http::UploadedFile)
  end

  def removed_photo_ids
    visit = params[:visit]
    visit.is_a?(ActionController::Parameters) ? Array(visit[:removed_photo_ids]).grep(String) : []
  end

  # Réaffiche le formulaire pour ne pas perdre la saisie.
  def too_many_visits
    @visit = current_user.visits.new(visit_params.merge(restaurant: @restaurant))
    flash.now[:alert] = t("visits.too_many")
    render :new, status: :too_many_requests
  end

  def too_many_changes
    @visit.assign_attributes(visit_params)
    flash.now[:alert] = t("visits.too_many_changes")
    render :edit, status: :too_many_requests
  end
end
