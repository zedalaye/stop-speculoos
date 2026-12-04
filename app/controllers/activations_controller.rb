class ActivationsController < ApplicationController
  before_action :require_no_authentication

  rate_limit to: 20, within: 10.minutes, by: :client_network, with: :too_many_requests

  before_action :set_user_from_token, only: :update

  # L'équipe proposée par une page d'équipe (voir RegistrationsController#new) est
  # cochée d'avance ; elle reste à confirmer ou à changer, et n'est enregistrée qu'avec le formulaire.
  def edit
    proposed = session[:proposed_team]
    @user = User.new(team: (proposed if Scoring::TEAMS.include?(proposed)))
  end

  def update
    @user.assign_attributes(activation_params.merge(activated_at: Time.current))

    if @user.save(context: [ :password_change, :team_choice ])
      sign_in(@user)
      redirect_to after_sign_in_path, status: :see_other, notice: I18n.t("auth.account_activated_successfully")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def set_user_from_token
    @user = User.not_suspended.find_by_token_for(:activation, text_param(params[:token]))

    unless @user
      redirect_to root_path, alert: I18n.t("auth.invalid_or_expired_token")
    end
  end

  def activation_params
    params.expect(user: [ :username, :password, :password_confirmation, :team ]).transform_values { |value| text_param(value) }
  end
end
