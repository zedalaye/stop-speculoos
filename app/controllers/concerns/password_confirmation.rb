# Action du compte connecté qui redemande son mot de passe. Les essais de toutes ces actions
# comptent ensemble, par compte et quel que soit le réseau : une session volée ne sert pas à
# deviner le mot de passe. Une limite renommée l'est aussi dans clear_password_limits.
module PasswordConfirmation
  extend ActiveSupport::Concern

  class_methods do
    def limit_password_attempts(only:)
      rate_limit name: "hour", scope: "account-password", to: 10, within: 1.hour, only: only, by: -> { current_user.id }, with: :too_many_requests
      rate_limit name: "day", scope: "account-password", to: 30, within: 1.day, only: only, by: -> { current_user.id }, with: :too_many_requests
    end
  end
end
