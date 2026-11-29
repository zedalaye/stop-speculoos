# Vérifie un fichier reçu en le décodant entièrement avec libvips, et le réencode : ni le
# type annoncé par le navigateur, ni l'extension, ni l'en-tête seul ne suffisent. Au
# moindre doute, et si libvips est absente, le fichier est refusé. Seule l'image
# réencodée est conservée, jamais le fichier reçu.
class Visit::PhotoFile
  MAX_BYTES = 5.megabytes
  MAX_PIXELS = 25_000_000
  MAX_SIDE = 2048 # plus grand côté de l'image conservée

  ACCEPTED_TYPES = %w[image/jpeg image/png image/webp].freeze # pour le formulaire
  CONTENT_TYPE = "image/webp" # des images conservées

  # key : clé d'erreur (activerecord.errors…visit.attributes.photos).
  class Rejected < StandardError
    attr_reader :key

    def initialize(key)
      @key = key
      super("photo refusée : #{key}")
    end
  end

  Sanitized = Data.define(:bytes, :width, :height)
  Format = Data.define(:signature, :loader)

  # On choisit nous-mêmes le décodeur : libvips n'essaie donc jamais ceux des autres
  # formats (SVG, PDF, TIFF…).
  FORMATS = [
    Format.new(/\A\xFF\xD8\xFF/n, :jpegload_buffer),
    Format.new(/\A\x89PNG\r\n\x1A\n/n, :pngload_buffer),
    Format.new(/\ARIFF.{4}WEBP/mn, :webpload_buffer)
  ].freeze

  # Photo d'iPhone : reconnue pour l'expliquer, mais refusée.
  HEIC = /\A.{4}ftyp(hei[cxms]|hev[cxms]|mif1|msf1)/mn

  # Une image à la fois par processus : une image de 25 mégapixels décodée en mémoire
  # occupe jusqu'à 200 Mo.
  DECODING = Mutex.new

  # Le chargement d'Active Storage désactive au passage les décodeurs non éprouvés de libvips.
  def self.vips_available?
    require "active_storage/vips"
    ActiveStorage::VIPS_AVAILABLE
  rescue LoadError, RuntimeError => error # libvips introuvable ou trop ancienne
    Rails.logger.error("[photos] libvips inutilisable : #{error.message}")
    false
  end

  def initialize(io)
    @io = io
  end

  # Image réencodée en WebP : orientation appliquée, couleurs en sRGB, réduite si besoin,
  # sans aucune métadonnée (EXIF, position GPS, XMP, miniature). Lève Rejected.
  def sanitized
    raise Rejected, :unverifiable unless self.class.vips_available?

    bytes = read
    raise Rejected, :invalid_image if bytes.blank?
    raise Rejected, :too_large if bytes.bytesize > MAX_BYTES

    raise Rejected, :heic if HEIC.match?(bytes)

    format = FORMATS.find { |candidate| candidate.signature.match?(bytes) }
    raise Rejected, :unsupported_format unless format

    DECODING.synchronize { reencode(bytes, format) }
  end

  private

  # Un octet de plus que la limite suffit pour savoir qu'elle est dépassée.
  def read
    @io.rewind
    @io.read(MAX_BYTES + 1)&.b
  end

  # thumbnail_image applique l'orientation, et l'écriture oblige libvips à décoder tous les
  # pixels. Ne pas appeler copy_memory, qui plante sur une image tronquée (ruby-vips 2.3).
  def reencode(bytes, format)
    image = ::Vips::Image.public_send(format.loader, bytes, access: :sequential, fail_on: :error)
    raise Rejected, :too_many_pixels if image.width * image.height > MAX_PIXELS
    raise Rejected, :unsupported_format if animated?(image)

    image = image.thumbnail_image(MAX_SIDE, height: MAX_SIDE, size: :down, export_profile: "srgb")
    Sanitized.new(image.webpsave_buffer(Q: 85, strip: true), image.width, image.height)
  rescue ::Vips::Error
    raise Rejected, :invalid_image
  end

  # Seule la première image d'une animation serait conservée.
  def animated?(image)
    image.get_fields.include?("n-pages") && image.get("n-pages") > 1
  end
end
