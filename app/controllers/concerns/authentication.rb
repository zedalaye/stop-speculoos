module Authentication
  extend ActiveSupport::Concern

  included do
    helper_method :current_user, :user_signed_in?
    before_action :set_current_user
  end

  private

  def set_current_user
    if session[:user_id]
      @current_user ||= User.find_by(id: session[:user_id])
      session[:user_id] = nil unless @current_user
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

  def sign_in(user)
    session[:user_id] = user.id
    @current_user = user
  end

  def sign_out
    session[:user_id] = nil
    @current_user = nil
  end
end
