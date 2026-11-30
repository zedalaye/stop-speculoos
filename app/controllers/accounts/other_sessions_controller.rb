module Accounts
  # Fermer les connexions ouvertes ailleurs. Sans mot de passe : quelqu'un qui craint pour
  # son compte doit pouvoir le faire tout de suite.
  class OtherSessionsController < ApplicationController
    before_action :require_authentication

    rate_limit to: 10, within: 1.hour, only: :destroy, by: -> { current_user.id }, with: :too_many_requests

    def destroy
      keep_only_this_session
      redirect_to account_path, status: :see_other, notice: t("accounts.sessions.closed")
    end
  end
end
