class PasswordResetsController < ApplicationController
  before_action :require_no_authentication, only: [ :new, :create, :edit, :update ]
  before_action :set_user_from_token, only: [ :edit, :update ]

  def new
  end

  def create
    user = User.find_by(email: params[:email])

    if user&.activated?
      UserMailer.password_reset(user).deliver_later
    end

    # Always show success message to avoid email enumeration
    redirect_to root_path, notice: I18n.t("auth.password_reset_email_sent")
  end

  def edit
  end

  def update
    @user.assign_attributes(password_reset_params)

    if @user.save(context: :password_change)
      redirect_to sign_in_path, notice: I18n.t("auth.password_reset_successfully")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def set_user_from_token
    @user = User.find_by_token_for(:password_reset, params[:token])

    unless @user
      redirect_to root_path, alert: I18n.t("auth.invalid_or_expired_token")
    end
  end

  def password_reset_params
    params.require(:user).permit(:password, :password_confirmation)
  end
end
