class UserMailer < ApplicationMailer
  def activation(user)
    @user = user
    @token = user.generate_token_for(:activation)
    @activation_url = activate_url(@token)

    mail to: @user.email, subject: I18n.t("user_mailer.activation.subject")
  end

  # Inscription avec l'adresse d'un compte déjà activé.
  def already_registered(user)
    @user = user

    mail to: @user.email, subject: I18n.t("user_mailer.already_registered.subject")
  end

  def password_reset(user)
    @user = user
    @token = user.generate_token_for(:password_reset)
    @reset_url = edit_password_reset_url(@token)

    mail to: @user.email, subject: I18n.t("user_mailer.password_reset.subject")
  end
end
