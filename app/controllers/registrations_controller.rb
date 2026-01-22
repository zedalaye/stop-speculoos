class RegistrationsController < ApplicationController
  before_action :require_no_authentication

  def new
    @user = User.new
  end

  def create
    @user = User.new(registration_params)

    if @user.save
      # Send activation email
      UserMailer.activation(@user).deliver_later
      redirect_to root_path, notice: I18n.t("auth.activation_email_sent")
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  def registration_params
    params.require(:user).permit(:email, :username)
  end
end
