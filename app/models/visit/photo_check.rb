# Vérifie une photo en la décodant entièrement avec libvips : ni le type annoncé par
# le navigateur, ni l'extension, ni l'en-tête seul ne suffisent. Au moindre doute, et
# si libvips est absente, la photo est refusée.
class Visit::PhotoCheck
  MAX_BYTES = 5.megabytes
  MAX_PIXELS = 25_000_000

  Format = Data.define(:content_type, :signature, :loader)

  # On choisit nous-mêmes le décodeur : libvips n'essaie donc jamais ceux des autres
  # formats (SVG, PDF, TIFF…).
  FORMATS = [
    Format.new("image/jpeg", /\A\xFF\xD8\xFF/n, :jpegload_buffer),
    Format.new("image/png", /\A\x89PNG\r\n\x1A\n/n, :pngload_buffer),
    Format.new("image/webp", /\ARIFF.{4}WEBP/mn, :webpload_buffer)
  ].freeze

  # Le chargement d'Active Storage désactive au passage les décodeurs non éprouvés de libvips.
  def self.vips_available?
    require "active_storage/vips"
    ActiveStorage::VIPS_AVAILABLE
  rescue LoadError, RuntimeError => error # libvips introuvable ou trop ancienne
    Rails.logger.error("[photos] libvips inutilisable : #{error.message}")
    false
  end

  # source : fichier reçu, ou blob déjà stocké. content_type : type retenu par Active Storage.
  def initialize(source, content_type:)
    @source = source
    @content_type = content_type
  end

  # Clé d'erreur (activerecord.errors…visit.attributes.photos), ou nil si la photo est acceptée.
  def error
    return :unverifiable unless self.class.vips_available?

    bytes = read
    return :invalid_image if bytes.blank?
    return :too_large if bytes.bytesize > MAX_BYTES

    format = FORMATS.find { |candidate| candidate.signature.match?(bytes) }
    return :unsupported_format unless format && format.content_type == @content_type

    decode_error(bytes, format)
  end

  private

  # Un octet de plus que la limite suffit pour savoir qu'elle est dépassée.
  def read
    case @source
    when ActiveStorage::Blob then @source.download_chunk(0..MAX_BYTES)
    when Pathname then File.binread(@source, MAX_BYTES + 1)
    when Hash then read_io(@source.fetch(:io))
    else read_io(@source)
    end&.b
  rescue ActiveStorage::FileNotFoundError, SystemCallError
    nil
  end

  def read_io(io)
    return unless io.respond_to?(:read) && io.respond_to?(:rewind)

    io.rewind
    io.read(MAX_BYTES + 1)
  ensure
    io.rewind if io.respond_to?(:rewind)
  end

  def decode_error(bytes, format)
    image = ::Vips::Image.public_send(format.loader, bytes, access: :sequential, fail_on: :error)
    return :too_many_pixels if image.width * image.height > MAX_PIXELS
    return :unsupported_format if animated?(image)

    image.avg # oblige libvips à décoder tous les pixels
    nil
  rescue ::Vips::Error
    :invalid_image
  end

  # Seule la première image d'une animation serait affichée, donc relue.
  def animated?(image)
    image.get_fields.include?("n-pages") && image.get("n-pages") > 1
  end
end
