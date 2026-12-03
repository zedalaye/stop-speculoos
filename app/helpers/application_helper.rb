module ApplicationHelper
  CONTACT_EMAIL = "contact@k-fe.fr".freeze

  # Lien de la navigation ; la page affichée est signalée.
  def nav_link(text, path)
    link_to text, path, class: "nav-link", aria: { current: ("page" if current_page?(path)) }
  end

  # « Ajouter une visite » : le formulaire, qui commence par chercher le restaurant ; sans
  # compte, l'inscription. Le formulaire se charge sans Turbo (voir GooglePlaces).
  def add_visit_link(**options)
    if user_signed_in?
      link_to t("visits.add_visit"), new_visit_path, data: { turbo: false }, **options
    else
      link_to t("visits.add_visit"), sign_up_path, **options
    end
  end

  # Pour les admins : ce qui attend une décision.
  def moderation_count
    Visit.pending_moderation.count + Restaurant.pending_moderation.count + PhotoReport.count
  end

  # État de modération d'une visite ou d'un restaurant.
  def status_badge(record)
    tag.span(t("#{record.model_name.plural}.status.#{record.status}"), class: "inline-flex items-center px-3 py-1 rounded-full text-sm font-medium bg-gray-100 text-gray-800")
  end
end
