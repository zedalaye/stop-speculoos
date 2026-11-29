class AdminMailer < ApplicationMailer
  # Ni photo, ni pseudo, ni restaurant : seulement un nombre et un lien.
  def photo_reports(admin, count)
    @count = count

    mail to: admin.email, subject: I18n.t("admin_mailer.photo_reports.subject", app: I18n.t("app.name"), count: count)
  end
end
