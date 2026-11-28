class SessionsController < ApplicationController
  before_action :require_no_authentication, only: [ :new, :create ]
  before_action :require_authentication, only: [ :destroy ]

  def new
  end

  def create
    user = User.find_by(email: params[:email])

    if user&.activated? && user.authenticate(params[:password])
      sign_in(user)
      redirect_to root_path, notice: I18n.t("auth.signed_in_successfully")
    elsif user && !user.activated?
      redirect_to sign_in_path, alert: I18n.t("auth.account_not_activated")
    else
      flash.now[:alert] = I18n.t("auth.invalid_credentials")
      render :new, status: :unprocessable_entity
    end
  end

  def destroy
    sign_out
    redirect_to root_path, notice: I18n.t("auth.signed_out_successfully")
  end
end
