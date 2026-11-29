class UserMailer < ApplicationMailer
  def activation(user)
    @user = user
    @token = user.generate_token_for(:activation)
    @activation_url = activate_url(anchor: @token)

    mail to: @user.email, subject: subject_with_name("user_mailer.activation.subject")
  end

  # Inscription avec l'adresse d'un compte déjà activé.
  def already_registered(user)
    @user = user

    mail to: @user.email, subject: subject_with_name("user_mailer.already_registered.subject")
  end

  def password_reset(user)
    @user = user
    @token = user.generate_token_for(:password_reset)
    @reset_url = new_password_url(anchor: @token)

    mail to: @user.email, subject: subject_with_name("user_mailer.password_reset.subject")
  end

  private

  def subject_with_name(key)
    I18n.t(key, app: I18n.t("app.name"))
  end
end
