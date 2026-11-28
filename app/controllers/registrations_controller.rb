class RegistrationsController < ApplicationController
  before_action :require_no_authentication

  def new
    @user = User.new
  end

  # La requête ne consulte pas les comptes : le compte est créé, ou retrouvé, par
  # SignUpJob. La réponse est donc la même dans tous les cas.
  def create
    email = text_param(registration_params[:email])

    if User.well_formed_email?(email)
      SignUpJob.perform_later(email)
      redirect_to root_path, notice: I18n.t("auth.sign_up_email_sent")
    else
      @user = User.new(email: email)
      @user.errors.add(:email, :invalid)
      render :new, status: :unprocessable_entity
    end
  end

  private

  def registration_params
    params.expect(user: [ :email ])
  end
end
