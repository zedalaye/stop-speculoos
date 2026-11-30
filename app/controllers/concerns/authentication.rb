module Authentication
  extend ActiveSupport::Concern

  # Adresse locale : un seul « / » au début. « //hote » ou « /\hote » mèneraient ailleurs.
  LOCAL_PATH = %r{\A/(?![/\\])[^\s\\]{0,500}\z}

  # La connexion s'est fermée pendant la requête.
  class SessionClosed < StandardError; end

  included do
    rescue_from SessionClosed, with: :back_to_sign_in
    helper_method :current_user, :user_signed_in?
    before_action :set_current_user
  end

  private

  def set_current_user
    return unless session[:user_session]

    @current_user = UserSession.resume(session[:user_session])&.user
    reset_session unless @current_user
  end

  def current_user
    @current_user
  end

  def user_signed_in?
    current_user.present?
  end

  def require_authentication
    unless user_signed_in?
      remember_requested_page
      redirect_to sign_in_path, alert: I18n.t("auth.please_sign_in")
    end
  end

  # Pour les autres comptes, les pages d'administration n'existent pas (404).
  def require_admin
    return require_authentication unless user_signed_in?

    raise ActionController::RoutingError, "Not Found" unless current_user.admin?
  end

  def require_no_authentication
    if user_signed_in?
      redirect_to root_path, alert: I18n.t("auth.already_signed_in")
    end
  end

  # Nouvelle session à la connexion (fixation de session) ; seule la page demandée
  # avant la connexion est reprise, par after_sign_in_path.
  def sign_in(user, token = UserSession.start(user))
    @after_sign_in_path = session[:return_to]
    reset_session
    session[:user_session] = token
    @current_user = user
  end

  # Ferme toutes les connexions du compte, puis rouvre celle de ce navigateur avec un autre
  # jeton : une copie de son cookie ne vaut plus rien non plus. Tout sous verrou, et seulement
  # si cette connexion est encore ouverte. Avec un bloc, seulement s'il renvoie vrai.
  def keep_only_this_session
    token = current_user.with_lock do
      raise SessionClosed unless UserSession.open?(session[:user_session], current_user)
      next if block_given? && !yield

      current_user.user_sessions.delete_all
      UserSession.start(current_user)
    end
    sign_in(current_user, token) if token
  end

  def back_to_sign_in
    reset_session
    @current_user = nil
    redirect_to sign_in_path, status: :see_other, alert: I18n.t("auth.please_sign_in")
  end

  # La connexion est supprimée en base : un cookie copié avant ne vaut plus rien.
  def sign_out
    UserSession.stop(session[:user_session])
    reset_session
    @current_user = nil
  end

  def after_sign_in_path
    @after_sign_in_path.presence || root_path
  end

  def remember_requested_page
    page = request.get? && request.format.html? && !turbo_frame_request?
    session[:return_to] = page && request.fullpath.match?(LOCAL_PATH) ? request.fullpath : nil
  end

  # Texte d'un paramètre, même si le client envoie une liste ou une structure.
  def text_param(value)
    value.is_a?(String) ? value : ""
  end
end
