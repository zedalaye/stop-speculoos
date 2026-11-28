module VisitsHelper
  def visit_speculoos_badge(visit)
    label = visit.has_speculoos? ? t("visits.has_speculoos") : t("visits.no_speculoos")
    colors = visit.has_speculoos? ? "bg-red-100 text-red-800" : "bg-green-100 text-green-800"

    tag.span(label, class: "inline-flex items-center px-3 py-1 rounded-full text-sm font-medium #{colors}")
  end

  def visit_status_badge(visit)
    tag.span(t("visits.status.#{visit.status}"), class: "inline-flex items-center px-3 py-1 rounded-full text-sm font-medium bg-gray-100 text-gray-800")
  end
end
