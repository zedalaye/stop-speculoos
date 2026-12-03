# La galerie de l'accueil : une vignette par visite, sa première photo. Seulement les visites
# validées de restaurants publiés, avec au moins une photo, remplacées comprises ; la plus
# récente d'abord. Ni auteur ni pseudo : l'équipe de la visite suffit.
#
# Filtres : équipe, accompagnement, région. Une valeur inconnue est ignorée. Quatre requêtes
# pour une page, quel que soit le nombre de vignettes (visites, restaurants, photos, fichiers),
# et une cinquième pour les régions proposées.
class Gallery
  PAGE_SIZE = 12
  MAX_PAGE = 200

  attr_reader :team, :accompaniment, :region, :page

  def initialize(team: nil, accompaniment: nil, region: nil, page: 1)
    @team = team if Scoring::TEAMS.include?(team)
    @accompaniment = accompaniment if Visit.accompaniments.key?(accompaniment)
    @region = region if Region::ALL.include?(region)
    @page = page.to_s.match?(/\A\d{1,4}\z/) ? page.to_i.clamp(1, MAX_PAGE) : 1
  end

  # Les filtres en vigueur, pour les adresses de la galerie.
  def filters
    { team:, served: accompaniment, region: }.compact
  end

  def filtered?
    filters.any?
  end

  # Les visites de la page, avec leur restaurant et leurs photos.
  def visits
    load_page.first
  end

  def next_page?
    load_page.last
  end

  def previous_page?
    page > 1
  end

  # Clés des régions qui ont au moins une visite dans la galerie, quels que soient les autres
  # filtres : choisir une région ne doit pas faire disparaître les autres.
  def regions
    @regions ||= Restaurant.where.not(region: nil).where(id: base.select(:restaurant_id)).distinct.pluck(:region)
  end

  private

  def base
    Visit.published.where(id: ActiveStorage::Attachment.where(record_type: "Visit", name: "photos").select(:record_id))
  end

  def filtered
    scope = base
    scope = scope.where(team:) if team
    scope = scope.where(accompaniment:) if accompaniment
    scope = scope.where(restaurant_id: Restaurant.where(region:).select(:id)) if region
    scope
  end

  def load_page
    @loaded ||= begin
      found = filtered.order(created_at: :desc, id: :desc).offset((page - 1) * PAGE_SIZE).limit(PAGE_SIZE + 1)
        .includes(:restaurant, photos_attachments: :blob).to_a
      [ found.first(PAGE_SIZE), found.size > PAGE_SIZE ]
    end
  end
end
