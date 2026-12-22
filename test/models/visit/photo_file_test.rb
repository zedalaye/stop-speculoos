require "test_helper"

class Visit::PhotoFileTest < ActiveSupport::TestCase
  setup { require_vips }

  test "accepte JPEG, PNG et WebP, conservés en WebP" do
    %w[.jpg .png .webp].each do |extension|
      result = sanitize(image.write_to_buffer(extension))
      assert_equal [ 20, 10 ], [ result.width, result.height ]
      assert_equal %w[VP8], riff_chunks(result.bytes)
    end
  end

  test "photo de téléphone : orientation appliquée, aucune métadonnée conservée" do
    original = phone_jpeg
    fields = decode_bytes(original).get_fields
    assert_includes fields, "exif-ifd3-GPSLatitude", "l'image de départ doit être géolocalisée"
    %w[xmp-data iptc-data icc-profile-data].each { |field| assert_includes fields, field }
    %w[Telephone XMP IPTC octets].each { |text| assert_includes original, text.b }

    result = sanitize(original)
    assert_equal [ 30, 60 ], [ result.width, result.height ]
    assert_equal [ 30, 60 ], decode(result).size
    assert_empty decode(result).get_fields.grep(/exif|xmp|iptc|icc|orientation|profile/)
    assert_no_match(/exif|gps|xmp|iptc|iccp|secret|telephone/i, result.bytes)
    assert_equal result.bytes.bytesize, result.bytes[4, 4].unpack1("V") + 8, "rien ne suit l'image"
    assert_equal %w[VP8], riff_chunks(result.bytes), "un seul bloc : l'image"
  end

  # Les copies d'une photo se reconnaissent à l'empreinte de l'image conservée.
  test "le même fichier donne toujours les mêmes octets" do
    noise = Vips::Image.gaussnoise(2500, 1800, seed: 1).gaussblur(3).cast(:uchar)
    photo = noise.bandjoin([ noise.rot180, noise ]).copy(interpretation: :srgb)
    files = [ photo.jpegsave_buffer(profile: "p3"), photo.webpsave_buffer, different_image, phone_jpeg ]
    files.each do |bytes|
      results = Array.new(3) { Thread.new { sanitize(bytes).bytes } }.map(&:value)
      assert_equal 1, results.uniq.size
    end
    assert_equal files.size, files.map { |bytes| sanitize(bytes).bytes }.uniq.size
  end

  test "toutes les orientations EXIF sont appliquées" do
    # Moitié gauche blanche, moitié droite noire.
    picture = (Vips::Image.black(20, 20, bands: 3) + 255).join(Vips::Image.black(20, 20, bands: 3), :horizontal).cast(:uchar)
    white_side = { 1 => :left, 2 => :right, 3 => :right, 4 => :left, 5 => :top, 6 => :top, 7 => :bottom, 8 => :bottom }
    white_side.each do |orientation, side|
      tagged = picture.mutate { |i| i.set_type!(GObject::GINT_TYPE, "orientation", orientation) }
      result = decode(sanitize(tagged.write_to_buffer(".jpg")))
      width, height = result.size
      points = { left: [ 2, height / 2 ], right: [ width - 3, height / 2 ], top: [ width / 2, 2 ], bottom: [ width / 2, height - 3 ] }
      assert_operator result.getpoint(*points.fetch(side)).first, :>, 200, "orientation #{orientation}"
    end
  end

  test "un profil de couleurs est converti en sRGB avant d'être retiré" do
    red = (image(64, 64) + [ 255, 0, 0 ]).cast(:uchar).copy(interpretation: :srgb)
    in_p3 = red.icc_transform("p3", input_profile: "srgb").jpegsave_buffer(Q: 100)
    assert_operator decode_bytes(in_p3).getpoint(30, 30).first, :<, 240, "le rouge sRGB doit différer en P3"

    pixel = decode(sanitize(in_p3)).getpoint(30, 30)
    [ 255, 0, 0 ].zip(pixel).each { |expected, actual| assert_in_delta expected, actual, 8 }
  end

  test "niveaux de gris, transparence, 16 bits et CMJN sont lisibles ensuite" do
    gray = Vips::Image.gaussnoise(32, 32).cast(:uchar)
    [
      gray.write_to_buffer(".jpg"),
      gray.bandjoin([ gray, gray, gray ]).copy(interpretation: :srgb).write_to_buffer(".png"),
      (gray.cast(:ushort) * 257).cast(:ushort).copy(interpretation: :grey16).write_to_buffer(".png"),
      gray.bandjoin([ gray, gray, gray ]).copy(interpretation: :cmyk).write_to_buffer(".jpg")
    ].each { |bytes| assert_equal :srgb, decode(sanitize(bytes)).interpretation }
  end

  test "une grande photo est réduite" do
    result = sanitize(image(4000, 3000).write_to_buffer(".jpg"))
    assert_equal [ 2048, 1536 ], [ result.width, result.height ]
  end

  test "refuse un contenu qui n'est pas une image acceptée" do
    svg = %(<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><script>1</script></svg>)
    [ "du texte", svg, "GIF89a\x01\x00\x01\x00\x00\x00\x00;", "%PDF-1.7\n", "II*\0" ].each do |content|
      assert_rejected :unsupported_format, content
    end
    assert_rejected :invalid_image, ""
  end

  test "reconnaît le HEIC des iPhone, pour l'expliquer" do
    %w[heic heix mif1].each { |brand| assert_rejected :heic, "\0\0\0\x18ftyp#{brand}\0\0\0\0mif1heic" }
    assert_rejected :unsupported_format, "\0\0\0\x18ftypavif\0\0\0\0"
  end

  test "refuse une signature d'image sans image derrière" do
    assert_rejected :invalid_image, "\x89PNG\r\n\x1A\n<html></html>".b
    assert_rejected :invalid_image, "\xFF\xD8\xFF\xE0<html></html>".b
    assert_rejected :invalid_image, "RIFF\x10\x00\x00\x00WEBP<html></html>".b
  end

  test "refuse une image tronquée" do
    noise = Vips::Image.gaussnoise(300, 300).cast(:uchar)
    %w[.jpg .png .webp].each do |extension|
      bytes = noise.write_to_buffer(extension)
      assert_rejected :invalid_image, bytes.byteslice(0, bytes.bytesize / 2)
    end
  end

  test "PNG et WebP : 25 mégapixels au plus, décodés en entier" do
    %w[.png .webp].each do |extension|
      bytes = Vips::Image.black(5001, 5000).write_to_buffer(extension)
      assert_operator bytes.bytesize, :<, 1.megabyte
      error = assert_raises(Visit::PhotoFile::Rejected) { sanitize(bytes) }
      assert_equal [ :too_many_pixels, { size: 25, limit: 25 } ], [ error.key, error.details ]
    end

    assert_equal 2048, sanitize(Vips::Image.black(5000, 5000).write_to_buffer(".png")).width
  end

  test "JPEG : 65 mégapixels au plus, même pour un petit fichier" do
    assert_equal 2048, sanitize(Vips::Image.black(13_000, 5000).write_to_buffer(".jpg")).width

    bytes = Vips::Image.black(13_001, 5000).write_to_buffer(".jpg")
    assert_operator bytes.bytesize, :<, 1.megabyte
    error = assert_raises(Visit::PhotoFile::Rejected) { sanitize(bytes) }
    assert_equal [ :too_many_pixels, { size: 65, limit: 65 } ], [ error.key, error.details ]
  end

  test "JPEG progressif : 25 mégapixels au plus, un capteur de 24 mégapixels passe" do
    assert_equal 2048, sanitize(Vips::Image.black(5712, 4284).jpegsave_buffer(interlace: true)).width

    error = assert_raises(Visit::PhotoFile::Rejected) { sanitize(Vips::Image.black(5001, 5000).jpegsave_buffer(interlace: true)) }
    assert_equal [ :too_many_pixels, { size: 25, limit: 25 } ], [ error.key, error.details ]
  end

  test "une seule image à la fois : après l'attente maximale, réessayer plus tard ; la place est toujours rendue" do
    decoding = Visit::PhotoFile::DECODING
    photo = different_image
    with_max_wait(0.05) do
      place = decoding.pop
      assert_rejected :busy, photo
      decoding.push(place)
      assert_equal 20, sanitize(photo).width
      assert_rejected :invalid_image, "\xFF\xD8\xFF\xE0<html></html>".b
      assert_equal 1, decoding.size
    end
  end

  test "une photo qui attend moins longtemps que le maximum passe" do
    place = Visit::PhotoFile::DECODING.pop
    waiting = Thread.new { sanitize(different_image).width }
    sleep 0.1
    Visit::PhotoFile::DECODING.push(place)
    assert_equal 20, waiting.value
  end

  # Capteurs de 50 et 64 mégapixels des téléphones Android (8192 × 6144, 9248 × 6936).
  test "JPEG d'un capteur de 50 ou 64 mégapixels : réduit à la lecture, orientation comprise" do
    [ [ 8192, 6144 ], [ 9248, 6936 ] ].each do |width, height|
      # Moitié gauche blanche, moitié droite noire, à tourner de 90° : le haut doit être blanc.
      half = width / 2
      picture = (Vips::Image.black(half, height, bands: 3) + 255).join(Vips::Image.black(width - half, height, bands: 3), :horizontal).cast(:uchar)
        .mutate { |i| i.set_type!(GObject::GINT_TYPE, "orientation", 6) }
      result = sanitize(picture.jpegsave_buffer)
      assert_equal [ 1536, 2048 ], [ result.width, result.height ], "#{width} × #{height}"
      decoded = decode(result)
      assert_operator decoded.getpoint(768, 10).first, :>, 200
      assert_operator decoded.getpoint(768, 2037).first, :<, 50
    end
  end

  test "un grand JPEG tronqué est refusé, même réduit à la lecture" do
    noise = Vips::Image.gaussnoise(6000, 4000).cast(:uchar)
    bytes = noise.jpegsave_buffer(Q: 50)
    assert_rejected :invalid_image, bytes.byteslice(0, bytes.bytesize * 3 / 4)
  end

  test "limite la taille à 15 Mo, et dit la taille du fichier" do
    assert_equal 15.megabytes, Visit::PhotoFile::MAX_BYTES
    just_enough = image.write_to_buffer(".png")
    just_enough += "\0" * (15.megabytes - just_enough.bytesize)
    assert_equal 20, sanitize(just_enough).width, "des octets en trop après l'image ne gênent pas à la limite"

    error = assert_raises(Visit::PhotoFile::Rejected) { sanitize(just_enough + "\0" * 1.megabyte) }
    assert_equal [ :too_large, { size: "16", limit: 15 } ], [ error.key, error.details ]
  end

  test "refuse une image animée" do
    frames = Vips::Image.black(10, 10).join(Vips::Image.black(10, 10) + 200, :vertical).cast(:uchar)
      .mutate { |i| i.set_type!(GObject::GINT_TYPE, "page-height", 10) }
    assert_rejected :unsupported_format, frames.webpsave_buffer
  end

  test "sans libvips, tout est refusé" do
    without_vips { assert_rejected :unverifiable, "du texte" }
  end

  private

  def sanitize(bytes)
    Visit::PhotoFile.new(StringIO.new(bytes)).sanitized
  end

  def with_max_wait(seconds)
    before = Visit::PhotoFile::MAX_WAIT
    silence_warnings { Visit::PhotoFile.const_set(:MAX_WAIT, seconds) }
    yield
  ensure
    silence_warnings { Visit::PhotoFile.const_set(:MAX_WAIT, before) }
  end

  def assert_rejected(key, bytes)
    error = assert_raises(Visit::PhotoFile::Rejected) { sanitize(bytes) }
    assert_equal key, error.key
  end

  def decode(result)
    decode_bytes(result.bytes)
  end

  def decode_bytes(bytes)
    Vips::Image.new_from_buffer(bytes, "")
  end

  # Noms des blocs d'un fichier WebP, sans les espaces de « VP8 ».
  def riff_chunks(bytes)
    names, position = [], 12
    while position < bytes.bytesize
      names << bytes[position, 4].strip
      size = bytes[position + 4, 4].unpack1("V")
      position += 8 + size + size % 2
    end
    names
  end
end

class Visit::PhotoFileBrowserSettingsTest < ActiveSupport::TestCase
  # Envoyer plus grand que ce qui est gardé ne ferait que ralentir l'envoi.
  test "réduction dans le navigateur : la taille gardée par le serveur, en qualité modérée" do
    assert_equal Visit::PhotoFile::MAX_SIDE, Visit::PhotoFile::BROWSER_SIDE
    assert_equal 0.8, Visit::PhotoFile::BROWSER_QUALITY
  end
end
