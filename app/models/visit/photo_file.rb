# Vérifie un fichier reçu en le décodant entièrement avec libvips, et le réencode : ni le
# type annoncé par le navigateur, ni l'extension, ni l'en-tête seul ne suffisent. Au
# moindre doute, et si libvips est absente, le fichier est refusé. Seule l'image
# réencodée est conservée, jamais le fichier reçu.
class Visit::PhotoFile
  MAX_BYTES = 15.megabytes

  # Un JPEG se lit en continu, et déjà réduit par libjpeg (1/2, 1/4 ou 1/8) tant que le plus grand
  # côté reste d'au moins MAX_SIDE. Mesuré avec libvips 8.18 (image bruitée, la pire à
  # compresser), mémoire en plus du processus : 65 mégapixels, 130 Mo (330 Mo si progressif),
  # moins qu'avant ce réglage pour 50 mégapixels (240 et 375 Mo) ; 108 mégapixels monteraient à
  # 170 et 490 Mo. 65 laisse passer les capteurs « 64 Mpx » (9248 × 6936). PNG et WebP, eux,
  # sont décodés en entier : 50 mégapixels coûteraient 500 Mo, d'où une limite plus basse.
  MAX_PIXELS_JPEG = 65_000_000
  MAX_PIXELS_OTHER = 25_000_000
  # Un JPEG progressif (ou en plusieurs passes) se relit une fois par passe : même limite que les
  # formats décodés en entier. Les appareils photo des téléphones n'en font pas, les applis de
  # retouche parfois ; 25 laisse passer un capteur de 24 mégapixels (5712 × 4284).
  MAX_PIXELS_PROGRESSIVE = 25_000_000
  MAX_SIDE = 2048 # plus grand côté de l'image conservée

  # Réduction faite par le navigateur avant l'envoi, pour les connexions mobiles : la taille que
  # garde le serveur, et une qualité qui donne environ 0,5 à 1 Mo pour une photo de téléphone.
  # Au-delà, les octets envoyés seraient perdus au réencodage.
  BROWSER_SIDE = MAX_SIDE
  BROWSER_QUALITY = 0.8

  ACCEPTED_TYPES = %w[image/jpeg image/png image/webp].freeze # pour le formulaire
  CONTENT_TYPE = "image/webp" # des images conservées

  # key : clé d'erreur (activerecord.errors…visit.attributes.photos). details : valeurs à
  # afficher dans le message (taille de la photo, limite…).
  class Rejected < StandardError
    attr_reader :key, :details

    def initialize(key, **details)
      @key = key
      @details = details
      super("photo refusée : #{key}")
    end
  end

  Sanitized = Data.define(:bytes, :width, :height)
  Format = Data.define(:name, :signature, :loader, :max_pixels)

  # On choisit nous-mêmes le décodeur : libvips n'essaie donc jamais ceux des autres
  # formats (SVG, PDF, TIFF…).
  FORMATS = [
    Format.new("jpeg", /\A\xFF\xD8\xFF/n, :jpegload_buffer, MAX_PIXELS_JPEG),
    Format.new("png", /\A\x89PNG\r\n\x1A\n/n, :pngload_buffer, MAX_PIXELS_OTHER),
    Format.new("webp", /\ARIFF.{4}WEBP/mn, :webpload_buffer, MAX_PIXELS_OTHER)
  ].freeze

  # Photo d'iPhone : reconnue pour l'expliquer, mais refusée.
  HEIC = /\A.{4}ftyp(hei[cxms]|hev[cxms]|mif1|msf1)/mn

  # Une image à la fois par processus : voir les mesures de mémoire plus haut. Une seule place,
  # prise puis rendue, dans l'ordre d'arrivée ; après MAX_WAIT secondes d'attente, la photo est
  # refusée (busy) pour ne pas retenir les autres pages.
  DECODING = Thread::Queue.new([ :place ])
  MAX_WAIT = 5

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

  # Pour le journal, sans rien du contenu : format, dimensions et taille, ce qui en est connu.
  def summary
    [ @format_name || "format inconnu", (@dimensions.join("×") if @dimensions), ("#{megabytes(@size)} Mo" if @size) ].compact.join(", ")
  end

  # Image réencodée en WebP : orientation appliquée, couleurs en sRGB, réduite si besoin,
  # sans aucune métadonnée (EXIF, position GPS, XMP, miniature). Lève Rejected.
  def sanitized
    raise Rejected, :unverifiable unless self.class.vips_available?

    bytes = read
    @size ||= bytes&.bytesize
    raise Rejected, :invalid_image if bytes.blank?
    raise Rejected.new(:too_large, size: megabytes(@size || bytes.bytesize), limit: MAX_BYTES / 1.megabyte) if bytes.bytesize > MAX_BYTES

    if HEIC.match?(bytes)
      @format_name = "heic"
      raise Rejected, :heic
    end

    format = FORMATS.find { |candidate| candidate.signature.match?(bytes) }
    raise Rejected, :unsupported_format unless format

    @format_name = format.name

    in_turn { reencode(bytes, format) }
  end

  private

  def in_turn
    place = DECODING.pop(timeout: MAX_WAIT)
    raise Rejected, :busy unless place

    yield
  ensure
    DECODING.push(place) if place
  end

  # Un octet de plus que la limite suffit pour savoir qu'elle est dépassée ; la taille réelle
  # est connue quand le fichier la donne, pour la dire à la personne.
  def read
    @io.rewind
    @size = @io.size if @io.respond_to?(:size)
    @io.read(MAX_BYTES + 1)&.b
  end

  def megabytes(bytes)
    ActiveSupport::NumberHelper.number_to_rounded(bytes.fdiv(1.megabyte), precision: 1, strip_insignificant_zeros: true)
  end

  # thumbnail_image applique l'orientation, et l'écriture oblige libvips à décoder tous les
  # pixels (libjpeg lit toutes les données, même pour une image réduite à la lecture). Ne pas
  # appeler copy_memory, qui plante sur une image tronquée (ruby-vips 2.3).
  def reencode(bytes, format)
    image = ::Vips::Image.public_send(format.loader, bytes, access: :sequential, fail_on: :error)
    @dimensions = [ image.width, image.height ]
    max_pixels = several_scans?(image) ? MAX_PIXELS_PROGRESSIVE : format.max_pixels
    if image.width * image.height > max_pixels
      raise Rejected.new(:too_many_pixels, size: (image.width * image.height).fdiv(1_000_000).round, limit: max_pixels / 1_000_000)
    end
    raise Rejected, :unsupported_format if animated?(image)

    shrink = jpeg_shrink(image) if format.loader == :jpegload_buffer
    image = ::Vips::Image.jpegload_buffer(bytes, access: :sequential, fail_on: :error, shrink: shrink) if shrink
    image = image.thumbnail_image(MAX_SIDE, height: MAX_SIDE, size: :down, export_profile: "srgb")
    Sanitized.new(image.webpsave_buffer(Q: 85, strip: true), image.width, image.height)
  rescue ::Vips::Error
    raise Rejected, :invalid_image
  end

  # Plus forte réduction à la lecture qui garde un plus grand côté d'au moins MAX_SIDE, ou nil.
  def jpeg_shrink(image)
    longest = [ image.width, image.height ].max
    [ 8, 4, 2 ].find { |factor| longest / factor >= MAX_SIDE }
  end

  # JPEG progressif ou en plusieurs passes, d'après l'en-tête lu par libvips.
  def several_scans?(image)
    image.get_fields.include?("jpeg-multiscan") && image.get("jpeg-multiscan") != 0
  end

  # Seule la première image d'une animation serait conservée.
  def animated?(image)
    image.get_fields.include?("n-pages") && image.get("n-pages") > 1
  end
end
