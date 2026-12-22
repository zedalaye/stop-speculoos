class RegistrationsController < ApplicationController
  before_action :require_no_authentication

  # La limite par adresse évite de se servir de l'inscription pour inonder quelqu'un d'e-mails.
  rate_limit name: "network", to: 10, within: 1.hour, only: :create, by: :client_network, with: :too_many_requests
  rate_limit name: "site", to: 30, within: 1.hour, only: :create, by: :client_site, with: :too_many_requests
  rate_limit name: "email", to: 3, within: 1.hour, only: :create, by: -> { mailbox_fingerprint(registration_params[:email]) }, with: :too_many_requests

  # Une page d'équipe envoie ici (?team=love) : l'équipe proposée est gardée dans la session
  # jusqu'à l'activation, qui la propose sans rien enregistrer. Valeur contrôlée : toute autre
  # est ignorée.
  def new
    session[:proposed_team] = params[:team] if Scoring::TEAMS.include?(params[:team])
    @user = User.new
  end

  # La requête ne consulte pas les comptes : le compte est créé, ou retrouvé, par
  # SignUpJob. La réponse est donc la même dans tous les cas.
  def create
    email = text_param(registration_params[:email])
    # La case de l'âge est vérifiée, jamais enregistrée.
    @age_confirmed = registration_params[:age_confirmed] == "1"
    well_formed = User.well_formed_email?(email)

    if well_formed && @age_confirmed
      return too_many_requests("errors.too_many_sign_ups") unless EmailBudget.spend_sign_up(network: client_network, site: client_site)

      SignUpJob.request(email)
      redirect_to root_path, notice: I18n.t("auth.sign_up_email_sent")
    else
      @user = User.new(email: email)
      @user.errors.add(:email, :invalid) unless well_formed
      @user.errors.add(:base, :age_not_confirmed, count: User::MINIMUM_AGE) unless @age_confirmed
      render :new, status: :unprocessable_entity
    end
  end

  private

  def registration_params
    params.expect(user: [ :email, :age_confirmed ])
  end
end
