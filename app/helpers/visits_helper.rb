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

  # Pour les admins, tout ce qui compte dans la note : libellé => valeur.
  def visit_rating(visit)
    answer = ->(value) { value.nil? ? t("visits.dont_know") : visit_answers.fetch(value) }
    score = visit.score

    rating = { t("admin.visits.team") => visit.team ? t("teams.names.#{visit.team}") : t("admin.visits.no_team") }
    rating[t("visits.accompaniment_rating")] = answer.(visit.accompaniment_rating) if visit.accompaniment_other?
    Scoring::QUESTIONS.each { |question| rating[t("visits.questions.#{question}.title")] = answer.(visit[question]) }
    rating.merge(t("admin.visits.score") => score ? "#{match_score_value(score)} / #{Scoring::SCALE}" : t("admin.visits.no_score"))
  end

  # Un visage par réponse, de la moins à la plus enthousiaste. Le libellé reste toujours
  # visible, et « Je ne sais pas » n'a pas de visage.
  FACES = %w[😐 🙂 😊 🤩].freeze

  # Boutons radio d'un fieldset, chacun dans son libellé. choices : valeur => texte.
  def visit_radios(form, attribute, choices, faces: false, **options)
    labels = choices.map do |value, text|
      radio = form.radio_button(attribute, value, **options)
      face = tag.span(FACES[value], aria: { hidden: true }) if faces && value.is_a?(Integer)
      tag.label(safe_join([ radio, face, tag.span(text) ].compact, " "), class: "choice")
    end
    tag.div(safe_join(labels), class: "choices")
  end

  # Vignette d'une photo, à ses proportions. Les dimensions évitent que la page bouge.
  def visit_photo_thumb(photo, number)
    width, height = photo.blob.metadata.values_at("width", "height")
    scale = [ 400.0 / [ width, height ].max, 1 ].min

    image_tag visit_photo_path(photo.record_id, photo, :thumb), alt: t("visits.photos.alt", number: number), loading: "lazy",
      width: (width * scale).round, height: (height * scale).round, class: "h-32 w-auto rounded"
  end

  # Textes de « Je suis au restaurant » (nearby_controller.js), par clé du contrôleur ; ceux de
  # Google seulement avec une clé (sans clé, la page ne parle pas de Google).
  def nearby_messages
    keys = %w[locating reading searching denied timeout unavailable unsupported too_many failed expired no_photo_position pending]
    keys += %w[google_searching google_unavailable google_none] if google_places_key
    keys.to_h { |key| [ key.camelize(:lower), t("visits.nearby.messages.#{key}") ] }.merge(
      "none" => t("visits.nearby.messages.none", radius: NearbyRestaurants::RADIUS),
      "imprecise" => t("visits.nearby.messages.imprecise", accuracy: NearbyRestaurants::MAX_ACCURACY),
      "foundOne" => t("visits.nearby.found.one"), "foundOther" => t("visits.nearby.found.other", count: "{count}"),
      "choose" => t("visits.find.choose"), "chooseNamed" => t("visits.find.choose_named", name: "{name}"),
      "distance" => t("visits.nearby.distance", distance: "{distance}"), "veryClose" => t("visits.nearby.very_close")
    )
  end
end
