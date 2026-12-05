module VisitsHelper
  def visit_accompaniment_badge(visit)
    tag.span(t("visits.served.#{visit.accompaniment}"), class: "inline-flex items-center px-3 py-1 rounded-full text-sm font-medium bg-gray-100 text-gray-800")
  end

  # La personne connectée a écrit cette visite. Une visite sans compte n'a pas d'auteur : ni
  # la personne non connectée, ni personne d'autre ne l'a écrite.
  def own_visit?(visit)
    visit.user_id.present? && visit.user_id == current_user&.id
  end

  # Pseudo, et équipe de la visite si elle en a une ; sans compte, l'équipe seule.
  def visit_author(visit)
    return t("visits.guest_author", team: t("teams.names.#{visit.team}")) if visit.guest?

    visit.team ? t("visits.author_with_team", username: visit.user.username, team: t("teams.names.#{visit.team}")) : visit.user.username
  end

  # Réponses possibles à une question, sans « Je préfère ne pas me prononcer ».
  def visit_answers
    Scoring::ANSWERS.each_with_index.to_h { |answer, value| [ value, t("visits.answers.#{answer}") ] }
  end

  # Réponse enregistrée, dans l'échelle de la visite (l'ancienne pour les plus anciennes, et
  # toujours pour « C'était bon et soigné ? », qui n'est plus demandé).
  OLD_ANSWERS = %i[not_really a_little a_lot hugely].freeze

  def visit_answer(value, old: false)
    return t("visits.no_opinion") if value.nil?

    old ? t("visits.old_answers.#{OLD_ANSWERS.fetch(value)}") : t("visits.answers.#{Scoring::ANSWERS.fetch(value)}")
  end

  # Pour les admins, ce qui fait les points de la visite : libellé => valeur.
  def visit_rating(visit)
    rating = { t("admin.visits.team") => visit.team ? t("teams.names.#{visit.team}") : t("admin.visits.no_team") }
    rating[t("admin.visits.author")] = t("admin.visits.guest") if visit.guest?
    rating[t("visits.accompaniment_rating")] = visit_answer(visit.accompaniment_rating, old: true) if visit.accompaniment_rating
    old = visit.answer_scale != Scoring::ANSWER_SCALE
    Scoring::QUESTIONS.each { |question| rating[t("visits.questions.#{question}.title")] = visit_answer(visit[question], old:) }
    points = visit.points
    rating.merge(t("admin.visits.points") => points ? t("admin.visits.points_value", count: points, points: points_value(points)) : t("admin.visits.no_points"))
  end

  # Un visage par réponse, de la moins bonne à la meilleure. Le libellé reste toujours
  # visible, et « Je préfère ne pas me prononcer » n'a pas de visage.
  FACES = %w[😕 🙂 🤩].freeze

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
