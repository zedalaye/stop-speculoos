# Envoi d'une visite par visit_upload_controller.js, qui suit la progression avec
# XMLHttpRequest. Celui-ci suivrait la redirection lui-même et consommerait le message destiné à
# la page d'arrivée : il reçoit donc l'adresse, et c'est le navigateur qui y va.
module VisitUploads
  extend ActiveSupport::Concern

  REQUEST_HEADER = "X-Visit-Upload"
  LOCATION_HEADER = "X-Upload-Location"

  included do
    # Autour de tout : les redirections des filtres (connexion, équipe) passent aussi par ici.
    prepend_around_action :answer_upload_with_location, only: [ :create, :update ]
  end

  private

  def answer_upload_with_location
    yield
    return unless request.headers[REQUEST_HEADER] && response.redirect?

    response.headers[LOCATION_HEADER] = response.headers.delete("Location")
    response.status = :created
    response.body = ""
  end
end
