# Requêtes que l'application ne peut pas traiter : 4xx plutôt qu'une erreur du serveur.
module MalformedRequests
  extend ActiveSupport::Concern

  included do
    before_action :refuse_null_bytes

    # Un formulaire réaffiché n'existe qu'en HTML. En HTML, un gabarit manquant est un bug.
    rescue_from ActionView::MissingTemplate do |error|
      raise error if request.formats.intersect?([ Mime[:html], Mime::ALL ])

      head :not_acceptable
    end
  end

  private

  # PostgreSQL n'accepte pas le caractère nul dans un texte.
  def refuse_null_bytes
    raise ActionController::BadRequest, "Null byte" if null_byte?(params.to_unsafe_h)
  end

  def null_byte?(value)
    case value
    when String then value.include?("\0")
    when Array then value.any? { |item| null_byte?(item) }
    when Hash then value.each_value.any? { |item| null_byte?(item) }
    end
  end
end
