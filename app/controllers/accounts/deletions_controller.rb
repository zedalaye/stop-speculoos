module Accounts
  # Supprimer son compte : page de confirmation, puis mot de passe redemandé.
  class DeletionsController < ApplicationController
    include PasswordConfirmation

    before_action :require_authentication

    limit_password_attempts only: :destroy

    def new
    end

    def destroy
      if current_user.delete_account(text_param(params.expect(user: [ :password_challenge ])[:password_challenge]))
        sign_out
        redirect_to root_path, status: :see_other, notice: t("accounts.deletion.done")
      else
        render :new, status: :unprocessable_entity
      end
    rescue User::LastAdminError
      render :new, status: :unprocessable_entity
    end
  end
end
