module Accounts
  # Supprimer son compte : page de confirmation, puis mot de passe redemandé.
  class DeletionsController < ApplicationController
    include PasswordConfirmation

    before_action :require_authentication

    limit_password_attempts only: :destroy

    def new
    end

    def destroy
      return refuse unless current_user.password?(text_param(params.expect(user: [ :password_challenge ])[:password_challenge]))

      current_user.delete_account!
      sign_out
      redirect_to root_path, status: :see_other, notice: t("accounts.deletion.done")
    rescue User::LastAdminError
      render :new, status: :unprocessable_entity
    end

    private

    def refuse
      current_user.refuse_current_password
      render :new, status: :unprocessable_entity
    end
  end
end
