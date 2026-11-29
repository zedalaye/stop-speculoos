class PasswordResetsController < ApplicationController
  before_action :require_no_authentication, only: [ :new, :create, :edit, :update ]

  rate_limit name: "network", to: 10, within: 1.hour, only: :create, by: :client_network, with: :too_many_requests
  rate_limit name: "site", to: 30, within: 1.hour, only: :create, by: :client_site, with: :too_many_requests
  rate_limit name: "email-network", to: 3, within: 1.hour, only: :create, by: -> { mailbox_from_site(params[:email]) }, with: :too_many_requests
  # Sur la durée d'un lien : quand la limite est atteinte, un lien encore valable a été envoyé.
  rate_limit name: "email", to: 5, within: User::PASSWORD_RESET_DELAY, only: :create, by: -> { mailbox_fingerprint(params[:email]) }, with: :too_many_requests
  rate_limit name: "token", to: 20, within: 10.minutes, only: [ :edit, :update ], by: :client_network, with: :too_many_requests

  before_action :set_user_from_token, only: :update

  def new
  end

  def create
    # La requête ne consulte pas les comptes : même réponse dans tous les cas.
    email = text_param(params[:email])
    PasswordResetJob.request(email) if User.well_formed_email?(email)

    redirect_to root_path, notice: I18n.t("auth.password_reset_email_sent")
  end

  def edit
    @user = User.new
  end

  def update
    @user.assign_attributes(password_reset_params)

    if @user.save(context: :password_change)
      clear_sign_in_limits(@user.email)
      redirect_to sign_in_path, notice: I18n.t("auth.password_reset_successfully")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def set_user_from_token
    @user = User.not_suspended.find_by_token_for(:password_reset, text_param(params[:token]))

    unless @user
      redirect_to root_path, alert: I18n.t("auth.invalid_or_expired_token")
    end
  end

  def password_reset_params
    params.expect(user: [ :password, :password_confirmation ]).transform_values { |value| text_param(value) }
  end
end
