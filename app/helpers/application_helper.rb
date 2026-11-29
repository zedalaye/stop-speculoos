module ApplicationHelper
  # État de modération d'une visite ou d'un restaurant.
  def status_badge(record)
    tag.span(t("#{record.model_name.plural}.status.#{record.status}"), class: "inline-flex items-center px-3 py-1 rounded-full text-sm font-medium bg-gray-100 text-gray-800")
  end
end
