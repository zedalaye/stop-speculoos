class ApplicationController < ActionController::Base
  include MalformedRequests
  include Authentication
  include RequestLimits

  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern, unless: :readable_by_any_browser?

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  around_action :use_locale

  private

  # Pages à lire avec n'importe quel navigateur (PagesController).
  def readable_by_any_browser?
    false
  end

  # Le temps de la requête seulement : la langue ne reste pas sur le processus.
  def use_locale(&)
    I18n.with_locale(extract_locale_from_accept_language_header || I18n.default_locale, &)
  end

  # Première langue de l'en-tête Accept-Language, si elle est prise en charge ;
  # sinon nil (langue par défaut) plutôt qu'une I18n::InvalidLocale.
  def extract_locale_from_accept_language_header
    locale = request.env["HTTP_ACCEPT_LANGUAGE"].to_s[/\A[a-z]{2}/]
    locale.to_sym if locale && I18n.available_locales.map(&:to_s).include?(locale)
  end
end
