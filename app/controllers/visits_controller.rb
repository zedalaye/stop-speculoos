class VisitsController < ApplicationController
  include GooglePlaces

  include GuestLimits
  include VisitUploads

  include JoinableRestaurants

  # Sans compte : chercher un restaurant publié et y ajouter une visite sans compte (GuestLimits).
  # Un restaurant nouveau, lui, demande un compte.
  before_action :require_authentication, except: [ :show, :new, :create, :thanks ]
  # Un autre nom : le même remplacerait la ligne précédente.
  before_action :require_account_for_new_restaurant, only: :create, unless: :chosen_restaurant?
  before_action :set_restaurant, only: [ :new, :create ], if: :chosen_restaurant?
  before_action :require_team, only: [ :new, :create ], if: :user_signed_in?
  before_action :set_own_visit, only: [ :edit, :update, :destroy ]

  helper_method :removed_photo_ids

  rate_limit to: 10, within: 1.hour, only: :create, by: -> { current_user.id }, with: :too_many_visits, if: :user_signed_in?
  # Un restaurant ajouté avec la visite compte aussi dans la limite des restaurants.
  rate_limit to: 10, within: 1.hour, only: :create, by: -> { current_user.id }, with: :too_many_restaurants, name: "restaurant", if: -> { user_signed_in? && !chosen_restaurant? }
  rate_limit to: 20, within: 1.hour, only: :update, by: -> { current_user.id }, with: :too_many_changes, name: "update"
  # Recherche d'un restaurant dans l'app, comme celle d'un lieu de Google (RestaurantsController#place).
  rate_limit to: 60, within: 10.minutes, only: :new, by: -> { current_user.id }, with: :too_many_searches, name: "search", if: -> { user_signed_in? && searching? }
  # Sans compte, par réseau (clé chiffrée, jamais l'adresse) : la recherche, et tous les envois,
  # réussis ou non (chaque photo se décode). Les visites enregistrées ont leur propre limite.
  rate_limit to: 60, within: 10.minutes, only: :new, by: -> { guest_network_key }, with: :too_many_searches, name: "guest-search", if: -> { !user_signed_in? && searching? }
  rate_limit to: GuestLimits::ATTEMPTS_PER_HOUR, within: 1.hour, only: :create, by: -> { guest_network_key }, with: :too_many_guest_attempts, name: "guest-attempts", unless: :user_signed_in?
  rate_limit to: GuestLimits::SITE_ATTEMPTS_PER_HOUR, within: 1.hour, only: :create, by: -> { guest_site_key }, with: :too_many_guest_site_attempts, name: "guest-site-attempts", if: -> { !user_signed_in? && guest_ipv6_site? }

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
    @visit = current_user ? current_user.visits.new(restaurant: @restaurant) : Visit.new(restaurant: @restaurant)
    render_new unless @restaurant
  end

  # Un restaurant nouveau s'enregistre avec la visite, ou rien ne l'est.
  def create
    return create_as_guest unless user_signed_in?

    @restaurant ||= current_user.restaurants.new(restaurant_params)
    @visit = current_user.visits.new(visit_params.merge(restaurant: @restaurant))

    if @visit.submit(new_photos: new_photos)
      notice = @visit.joined_known_restaurant? ? "visits.created_in_known_restaurant" : "visits.created_successfully"
      redirect_to @visit, status: :see_other, notice: t(notice)
    else
      log_refusal
      render_new status: refusal_status
    end
  end

  # Après une visite sans compte : merci, et l'invitation à s'inscrire. Rien de la visite ici.
  def thanks
    @restaurant = Restaurant.published.find_by(id: text_param(params[:restaurant_id]))
  end

  def edit
    @visit.forget_old_answers
  end

  def update
    if @visit.revise(visit_params, new_photos: new_photos, removed_photo_ids: removed_photo_ids)
      redirect_to @visit, status: :see_other, notice: t("visits.updated_successfully")
    else
      log_refusal
      render :edit, status: refusal_status
    end
  end

  def destroy
    @visit.destroy!
    redirect_to visits_path, status: :see_other, notice: t("visits.deleted_successfully")
  end

  private

  # Visite sans compte, dans un restaurant publié : une place réservée dans les limites de
  # GuestLimits, rendue si la visite n'est pas enregistrée, même après une exception.
  def create_as_guest
    @visit = new_guest_visit
    refusal = reserve_guest_visit(@restaurant)
    return refuse_guest_visit(refusal) if refusal

    begin
      saved = @visit.submit(new_photos: new_photos)
    ensure
      release_guest_visit unless saved
    end

    if saved
      redirect_to visit_thanks_path(restaurant_id: @restaurant.id), status: :see_other
    else
      log_refusal
      render :new, status: refusal_status
    end
  end

  # Les empreintes du réseau et du site comptent ses visites en attente (Visit#submission_refusal).
  def new_guest_visit
    Visit.new(guest_visit_params.merge(restaurant: @restaurant, guest_network: guest_network_key, guest_site: guest_site_key))
  end

  def refuse_guest_visit(refusal)
    flash.now[:alert] = t("visits.guest.#{refusal}", count: GuestLimits::VISITS_PER_HOUR)
    render :new, status: :too_many_requests
  end

  def too_many_guest_attempts
    @visit = new_guest_visit
    refuse_guest_visit(:too_many)
  end

  def too_many_guest_site_attempts
    @visit = new_guest_visit
    refuse_guest_visit(:network_busy)
  end

  # Motifs d'un formulaire refusé (champ et clé d'erreur, jamais ce qui a été saisi) : pour
  # comprendre un refus qu'une personne signale. Le détail d'une photo refusée est dans PhotoBatch.
  def log_refusal
    reasons = [ @visit, @restaurant ].compact.flat_map { |record| record.errors.errors }.map do |error|
      "#{error.attribute}:#{error.type.is_a?(Symbol) ? error.type : "message"}"
    end.uniq
    logger.info("[visites] formulaire refusé : #{reasons.join(", ").presence || "sans motif"}")
  end

  # 503 quand trop de photos attendent leur tour : visit_upload_controller.js garde alors la page
  # telle quelle, avec les photos choisies.
  def refusal_status
    @visit.errors.of_kind?(:photos, :busy) ? :service_unavailable : :unprocessable_entity
  end

  def require_account_for_new_restaurant
    require_authentication
  end

  def chosen_restaurant?
    params.key?(:restaurant_id)
  end

  def searching?
    !chosen_restaurant? && text_param(params[:q]).present?
  end

  # Visible du compte, ou en attente d'un autre compte dont il a choisi le lieu chez Google.
  def set_restaurant
    @restaurant = joinable_restaurant(text_param(params[:restaurant_id])) ||
      Restaurant.visible_to(current_user).open_to_visits.find(params[:restaurant_id])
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
    @restaurant ||= current_user&.restaurants&.new
    # Le formulaire du restaurant nouveau vient après une recherche, ou pour réafficher une saisie.
    # Avant, il est là mais caché, s'il y a une clé de Google : « Chercher autour de moi chez
    # Google » le montre (nearby_controller.js). Google n'est contacté qu'après un clic.
    @new_restaurant_form = user_signed_in? && (@query.present? || @restaurant.address.present? || @visit.errors.any?)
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
    params.expect(visit: [ :accompaniment, *Scoring::QUESTIONS, :comment ])
  end

  # Sans compte : l'équipe de cette visite, et la cession de la photo et de l'avis.
  def guest_visit_params
    params.expect(visit: [ :team, :accompaniment, *Scoring::QUESTIONS, :comment, :rights_waived ])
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
    render_new status: :too_many_requests, search: false
  end

  # La page de recherche, vide.
  def too_many_searches
    @visit = current_user ? current_user.visits.new : Visit.new
    flash.now[:alert] = t("visits.too_many_searches")
    render_new status: :too_many_requests, search: false
  end

  def too_many_changes
    @visit.assign_attributes(visit_params)
    flash.now[:alert] = t("visits.too_many_changes")
    render :edit, status: :too_many_requests
  end
end
