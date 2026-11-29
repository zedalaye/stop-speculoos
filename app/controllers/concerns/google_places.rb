# Complétion d'adresse de Google : son script et ses sources, sur les seules pages qui
# affichent le formulaire d'un restaurant. Ces pages se chargent et se quittent toujours
# entièrement, sinon Turbo garderait la CSP et les scripts de la page d'avant.
module GooglePlaces
  extend ActiveSupport::Concern

  CSP_SOURCES = {
    "frame-src" => %w[https://*.google.com],
    "script-src" => %w[https://maps.googleapis.com],
    "img-src" => %w[https://*.googleapis.com https://*.gstatic.com https://*.google.com https://*.ggpht.com https://*.googleusercontent.com],
    "font-src" => %w[https://fonts.gstatic.com],
    "connect-src" => %w[https://*.googleapis.com https://*.gstatic.com https://*.google.com],
    "worker-src" => %w[blob:]
  }.freeze

  included do
    helper_method :google_places_key
  end

  private

  def google_places_key
    ENV["GOOGLE_MAPS_API_KEY"].presence if user_signed_in?
  end

  # À appeler juste avant d'afficher le formulaire.
  def allow_google_places
    return unless google_places_key

    policy = request.content_security_policy.clone
    CSP_SOURCES.each { |directive, sources| policy.directives[directive] += sources }
    # Google insère des éléments <style> sans nonce (les attributs restent bloqués).
    policy.style_src_elem :self, "https://fonts.googleapis.com", :unsafe_inline
    request.content_security_policy = policy
  end
end
