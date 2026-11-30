module Accounts
  # Changer de mot de passe, contre l'actuel. Les autres connexions se ferment ; celle-ci
  # continue, avec un nouveau jeton.
  class PasswordsController < ApplicationController
    include PasswordConfirmation

    before_action :require_authentication

    limit_password_attempts only: :update

    def update
      fields = password_params

      if keep_only_this_session { current_user.change_password(**fields) }
        clear_password_limits(current_user)
        redirect_to account_path, status: :see_other, notice: t("accounts.password.changed")
      else
        render "accounts/show", status: :unprocessable_entity
      end
    end

    private

    def password_params
      fields = params.expect(user: [ :password_challenge, :password, :password_confirmation ])
      { current: text_param(fields[:password_challenge]), password: text_param(fields[:password]), password_confirmation: text_param(fields[:password_confirmation]) }
    end
  end
end
