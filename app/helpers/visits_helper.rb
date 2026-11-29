module VisitsHelper
  def visit_accompaniment_badge(visit)
    tag.span(t("visits.served.#{visit.accompaniment}"), class: "inline-flex items-center px-3 py-1 rounded-full text-sm font-medium bg-gray-100 text-gray-800")
  end

  # Pseudo, et équipe de la visite si elle en a une.
  def visit_author(visit)
    visit.team ? t("visits.author_with_team", username: visit.user.username, team: t("teams.names.#{visit.team}")) : visit.user.username
  end

  # Réponses possibles à une question, sans « Je ne sais pas ».
  def visit_answers
    Scoring::ANSWERS.each_with_index.to_h { |answer, value| [ value, t("visits.answers.#{answer}") ] }
  end

  # Boutons radio d'un fieldset, chacun dans son libellé. choices : valeur => texte.
  def visit_radios(form, attribute, choices, **options)
    labels = choices.map do |value, text|
      radio = form.radio_button(attribute, value, **options, class: "size-4 accent-indigo-600 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-indigo-600")
      tag.label(safe_join([ radio, text ], " "), class: "flex items-center gap-2 py-1 text-gray-700 cursor-pointer")
    end
    tag.div(safe_join(labels), class: "flex flex-col sm:flex-row sm:flex-wrap sm:gap-x-6")
  end

  # Vignette d'une photo, à ses proportions. Les dimensions évitent que la page bouge.
  def visit_photo_thumb(photo, number)
    width, height = photo.blob.metadata.values_at("width", "height")
    scale = [ 400.0 / [ width, height ].max, 1 ].min

    image_tag visit_photo_path(photo.record_id, photo, :thumb), alt: t("visits.photos.alt", number: number), loading: "lazy",
      width: (width * scale).round, height: (height * scale).round, class: "h-32 w-auto rounded"
  end
end
