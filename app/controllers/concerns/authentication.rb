module Authentication
  extend ActiveSupport::Concern

  # Adresse locale : un seul « / » au début. « //hote » ou « /\hote » mèneraient ailleurs.
  LOCAL_PATH = %r{\A/(?![/\\])[^\s\\]{0,500}\z}

  included do
    helper_method :current_user, :user_signed_in?
    before_action :set_current_user
  end

  private

  def set_current_user
    return unless session[:user_id]

    user = User.activated.find_by(id: session[:user_id])
    if user && user.session_key == session[:session_key]
      @current_user = user
    else
      reset_session
    end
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
  def sign_in(user)
    @after_sign_in_path = session[:return_to]
    reset_session
    session[:user_id] = user.id
    session[:session_key] = user.session_key
    @current_user = user
  end

  def sign_out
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
    value.is_a?(String) ? value.delete("\0") : ""
  end
end
