class SessionsController < ApplicationController
  before_action :require_no_authentication, only: [ :new, :create ]
  before_action :require_authentication, only: [ :destroy ]

  rate_limit name: "network", to: 10, within: 3.minutes, only: :create, by: :client_network, with: :too_many_requests
  # Par adresse et réseau d'abord : les limites par adresse seule, bien plus hautes, ne
  # comptent que ce qui a passé les autres. Une limite renommée l'est aussi dans
  # clear_password_limits.
  rate_limit name: "email-network", to: 10, within: 1.hour, only: :create, by: -> { email_from_site(params[:email]) }, with: :too_many_requests
  rate_limit name: "email-hour", to: 100, within: 1.hour, only: :create, by: -> { email_fingerprint(params[:email]) }, with: :too_many_requests
  rate_limit name: "email-day", to: 300, within: 1.day, only: :create, by: -> { email_fingerprint(params[:email]) }, with: :too_many_requests

  def new
  end

  # Même refus pour un compte inconnu, non activé ou un mauvais mot de passe.
  def create
    user = User.authenticate_activated(email: text_param(params[:email]), password: text_param(params[:password]))

    if user
      sign_in(user)
      redirect_to after_sign_in_path, status: :see_other, notice: I18n.t("auth.signed_in_successfully")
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
