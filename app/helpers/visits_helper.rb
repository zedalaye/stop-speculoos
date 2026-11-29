module VisitsHelper
  def visit_speculoos_badge(visit)
    label = visit.has_speculoos? ? t("visits.has_speculoos") : t("visits.no_speculoos")
    colors = visit.has_speculoos? ? "bg-red-100 text-red-800" : "bg-green-100 text-green-800"

    tag.span(label, class: "inline-flex items-center px-3 py-1 rounded-full text-sm font-medium #{colors}")
  end

  # Vignette d'une photo, à ses proportions. Les dimensions évitent que la page bouge.
  def visit_photo_thumb(photo, number)
    width, height = photo.blob.metadata.values_at("width", "height")
    scale = [ 400.0 / [ width, height ].max, 1 ].min

    image_tag visit_photo_path(photo.record_id, photo, :thumb), alt: t("visits.photos.alt", number: number), loading: "lazy",
      width: (width * scale).round, height: (height * scale).round, class: "h-32 w-auto rounded"
  end
end
