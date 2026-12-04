class VisitsController < ApplicationController
  include GooglePlaces

  before_action :require_authentication, except: :show
  before_action :set_restaurant, only: [ :new, :create ], if: :chosen_restaurant?
  before_action :require_team, only: [ :new, :create ]
  before_action :set_own_visit, only: [ :edit, :update, :destroy ]

  helper_method :removed_photo_ids

  rate_limit to: 10, within: 1.hour, only: :create, by: -> { current_user.id }, with: :too_many_visits
  # Un restaurant ajouté avec la visite compte aussi dans la limite des restaurants.
  rate_limit to: 10, within: 1.hour, only: :create, by: -> { current_user.id }, with: :too_many_restaurants, name: "restaurant", unless: :chosen_restaurant?
  rate_limit to: 20, within: 1.hour, only: :update, by: -> { current_user.id }, with: :too_many_changes, name: "update"
  # Recherche d'un restaurant dans l'app, comme celle d'un lieu de Google (RestaurantsController#place).
  rate_limit to: 60, within: 10.minutes, only: :new, by: -> { current_user.id }, with: :too_many_searches, name: "search", if: :searching?

  # « Mes visites », quel que soit leur état.
  def index
    @visits = current_user.visits.recent.includes(:restaurant, :user, photos_attachments: :blob)
    @tally = Reaction::Tally.new(@visits, current_user)
  end

  def show
    @visit = Visit.visible_to(current_user).find(params[:id])
    @tally = Reaction::Tally.new(@visit, current_user)
  end

  # Depuis la fiche d'un restaurant, il est déjà choisi ; sinon, on le cherche d'abord.
  def new
    @visit = current_user.visits.new(restaurant: @restaurant)
    render_new unless @restaurant
  end

  # Un restaurant nouveau s'enregistre avec la visite, ou rien ne l'est.
  def create
    @restaurant ||= current_user.restaurants.new(restaurant_params)
    @visit = current_user.visits.new(visit_params.merge(restaurant: @restaurant))

    if @visit.submit(new_photos: new_photos)
      notice = @visit.joined_known_restaurant? ? "visits.created_in_known_restaurant" : "visits.created_successfully"
      redirect_to @visit, status: :see_other, notice: t(notice)
    else
      log_refusal
      render_new status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @visit.revise(visit_params, new_photos: new_photos, removed_photo_ids: removed_photo_ids)
      redirect_to @visit, status: :see_other, notice: t("visits.updated_successfully")
    else
      log_refusal
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @visit.destroy!
    redirect_to visits_path, status: :see_other, notice: t("visits.deleted_successfully")
  end

  private

  # Motifs d'un formulaire refusé (champ et clé d'erreur, jamais ce qui a été saisi) : pour
  # comprendre un refus qu'une personne signale. Le détail d'une photo refusée est dans PhotoBatch.
  def log_refusal
    reasons = [ @visit, @restaurant ].compact.flat_map { |record| record.errors.errors }.map do |error|
      "#{error.attribute}:#{error.type.is_a?(Symbol) ? error.type : "message"}"
    end.uniq
    logger.info("[visites] formulaire refusé : #{reasons.join(", ").presence || "sans motif"}")
  end

  def chosen_restaurant?
    params.key?(:restaurant_id)
  end

  def searching?
    !chosen_restaurant? && text_param(params[:q]).present?
  end

  def set_restaurant
    @restaurant = Restaurant.visible_to(current_user).open_to_visits.find(params[:restaurant_id])
  end

  # Les comptes d'avant les équipes choisissent la leur avant leur prochaine visite.
  def require_team
    return if current_user.team

    session[:return_to] = @restaurant ? new_restaurant_visit_path(@restaurant) : new_visit_path
    redirect_to account_path, status: :see_other, alert: t("teams.required")
  end

  # Le formulaire, avec son restaurant déjà choisi, ou la recherche du restaurant : dans
  # l'app (q, page), puis chez Google après un clic, pour en ajouter un.
  def render_new(status: :ok, search: true)
    return render(:new, status: status) if chosen_restaurant?

    @query = search ? text_param(params[:q]).squish.first(Restaurant::SEARCH_MAX_LENGTH) : ""
    @page = text_param(params[:page]).to_i.clamp(1, Restaurant::SEARCH_MAX_PAGES)
    @results, @more_results = Restaurant.search(@query, user: current_user, page: @page)
    @restaurant ||= current_user.restaurants.new
    # Le formulaire du restaurant nouveau vient après une recherche, ou pour réafficher une saisie.
    # Avant, il est là mais caché, s'il y a une clé de Google : « Chercher autour de moi chez
    # Google » le montre (nearby_controller.js). Google n'est contacté qu'après un clic.
    @new_restaurant_form = @query.present? || @restaurant.address.present? || @visit.errors.any?
    allow_google_places if @new_restaurant_form || google_places_key
    render :find_restaurant, status: status
  end

  # Seuls ces champs viennent du navigateur ; la région est déduite de l'adresse.
  def restaurant_params
    params.expect(restaurant: [ :name, :address, :latitude, :longitude, :google_place_id ])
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
    refuse_creation "visits.too_many"
  end

  def too_many_restaurants
    refuse_creation "visits.too_many_restaurants"
  end

  def refuse_creation(message)
    @restaurant ||= current_user.restaurants.new(restaurant_params)
    @visit = current_user.visits.new(visit_params.merge(restaurant: @restaurant))
    flash.now[:alert] = t(message)
    render_new status: :too_many_requests
  end

  # La page de recherche, vide.
  def too_many_searches
    @visit = current_user.visits.new
    flash.now[:alert] = t("visits.too_many_searches")
    render_new status: :too_many_requests, search: false
  end

  def too_many_changes
    @visit.assign_attributes(visit_params)
    flash.now[:alert] = t("visits.too_many_changes")
    render :edit, status: :too_many_requests
  end
end
