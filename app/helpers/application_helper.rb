module ApplicationHelper
  CONTACT_EMAIL = "contact@k-fe.fr".freeze

  # Lien de la navigation ; la page affichée est signalée.
  def nav_link(text, path)
    link_to text, path, class: "nav-link", aria: { current: ("page" if current_page?(path)) }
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
