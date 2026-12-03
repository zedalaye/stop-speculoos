# Photos ajoutées à une visite. Elles sont stockées avec leurs variantes avant
# l'enregistrement de la visite et hors de toute transaction : une panne de stockage ne
# laisse ni visite sans ses photos, ni fichier que la base ne connaît pas.
class Visit::PhotoBatch
  # Marque les images passées par PhotoFile : Visit n'accepte qu'elles.
  MARK = "sanitized"

  # details : valeurs à afficher dans le message de la première erreur.
  attr_reader :blobs, :details

  def self.sanitized?(blob)
    blob.metadata[MARK] == true
  end

  def initialize(files)
    @files = files
    @blobs = []
    @details = {}
  end

  # Réencode puis stocke les fichiers. Renvoie la clé de la première erreur, ou nil.
  def store
    images = @files.map { |file| sanitized(file) }
    images.each { |image| upload(image) }
    nil
  rescue Visit::PhotoFile::Rejected => error
    @details = error.details
    error.key
  rescue StandardError => error # tout ce que le stockage peut lever, selon le service
    Rails.logger.error("[photos] stockage impossible : #{error.class} #{error.message}")
    :storage_unavailable
  end

  # À appeler si la visite n'a pas été enregistrée.
  def discard
    @blobs.each { |blob| PurgePhotoJob.perform_later(blob.id) }
  end

  private

  # Le motif d'un refus est journalisé, avec format, dimensions et taille, jamais le nom du
  # fichier ni son contenu : pour comprendre un refus qu'une personne signale.
  def sanitized(file)
    photo = Visit::PhotoFile.new(file)
    photo.sanitized
  rescue Visit::PhotoFile::Rejected => error
    Rails.logger.info("[photos] refusée : #{error.key} (#{photo.summary})")
    raise
  end

  # Le nom du fichier reçu n'est pas conservé. analyzed : dimensions déjà connues, inutile
  # qu'Active Storage relise le fichier.
  def upload(image)
    blob = ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new(image.bytes), filename: "photo.webp", content_type: Visit::PhotoFile::CONTENT_TYPE, identify: false,
      metadata: { MARK => true, analyzed: true, width: image.width, height: image.height }
    )
    @blobs << blob
    Visit.photo_variants.each_value { |variant| blob.variant(variant.transformations).processed }
  end
end
