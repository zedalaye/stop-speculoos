# Seul chemin vers une photo : une variante, à qui peut voir la visite. L'image réencodée
# complète n'est jamais servie.
class VisitPhotosController < ApplicationController
  # Pour une image ouverte seule : rien d'autre que l'image, et la mise en page qu'ajoute
  # le navigateur.
  IMAGE_CSP = "default-src 'none'; img-src 'self'; style-src-attr 'unsafe-inline'; frame-ancestors 'self'"

  # Pas de cookie sur une réponse qui peut être gardée dans un cache public.
  before_action -> { request.session_options[:skip] = true }

  # Pour les pointes, puis pour le trafic dans la durée.
  rate_limit name: "minute", to: 600, within: 1.minute, by: :client_network, with: -> { head :too_many_requests }
  rate_limit name: "hours", to: 10_000, within: 6.hours, by: :client_site, with: -> { head :too_many_requests }

  rescue_from ActiveStorage::FileNotFoundError, with: -> { head :not_found }

  # Stockage injoignable, trop lent ou en panne. Les autres erreurs restent des 500.
  rescue_from "Seahorse::Client::NetworkingError", with: :storage_unavailable
  rescue_from "Aws::S3::Errors::ServiceError" do |error|
    raise error unless error.context.http_response.status_code >= 500

    storage_unavailable(error)
  end

  def show
    visit = Visit.visible_to(current_user).find(params[:visit_id])
    photo = visit.photos_attachments.find(params[:id])

    set_headers(visit)
    return unless stale?(etag: [ photo.blob.key, params[:variant] ], public: visit.published?)

    variant = photo.variant(params[:variant].to_sym).processed
    send_data display_service(variant.image.blob).download(variant.key), type: variant.content_type, disposition: "inline", filename: "photo.webp"
  end

  private

  # Service aux délais courts (config/storage.yml), s'il y en a un.
  def display_service(blob)
    ActiveStorage::Blob.services.fetch("#{blob.service_name}_display") { blob.service }
  end

  def storage_unavailable(error)
    Rails.logger.error("[photos] affichage impossible : #{error.class}")
    response.headers.delete("ETag")
    no_store
    head :service_unavailable
  end

  # Publiée : cinq minutes, pour qu'un retrait prenne vite effet. Sinon, rien n'est
  # réutilisé sans repasser par ici.
  def set_headers(visit)
    if visit.published?
      expires_in 5.minutes, public: true
    else
      expires_in 0, must_revalidate: true
    end
    response.headers["Content-Security-Policy"] = IMAGE_CSP
    # Pas d'affichage depuis un autre site, qui consommerait notre trafic.
    response.headers["Cross-Origin-Resource-Policy"] = "same-origin"
  end
end
