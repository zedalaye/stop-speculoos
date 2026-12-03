module GalleryHelper
  # Régions proposées par les filtres : [ nom, clé ], par ordre alphabétique.
  def gallery_regions(gallery)
    gallery.regions.map { |key| [ t("regions.#{key}"), key ] }.sort_by { |name, _| I18n.transliterate(name).downcase }
  end

  # Première photo de la visite, en vignette. Le nom du restaurant, dans la même vignette,
  # la décrit : pas de texte de remplacement. Les dimensions évitent que la page bouge ;
  # les vignettes se chargent au fil du défilement.
  def gallery_thumb(visit)
    photo = visit.ordered_photos.first
    width, height = photo.blob.metadata.values_at("width", "height")
    options = { alt: "", loading: "lazy", decoding: "async" }
    if width && height
      scale = [ 400.0 / [ width, height ].max, 1 ].min
      options.merge!(width: (width * scale).round, height: (height * scale).round)
    end

    image_tag visit_photo_path(visit, photo, :thumb), **options
  end
end
