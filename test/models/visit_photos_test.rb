require "test_helper"

class VisitPhotosTest < ActiveSupport::TestCase
  setup do
    next if Visit::PhotoCheck.vips_available?

    flunk "libvips est indispensable en CI" if ENV["CI"]
    skip "libvips n'est pas installée"
  end

  test "accepte JPEG, PNG et WebP" do
    { "a.jpg" => "image/jpeg", "a.png" => "image/png", "a.webp" => "image/webp" }.each do |name, type|
      visit = visit_with(image.write_to_buffer(File.extname(name)), name, type)
      assert visit.valid?, "#{name} : #{visit.errors.full_messages.to_sentence}"
      assert_equal type, visit.photos.first.content_type
    end
  end

  test "une photo acceptée est enregistrée en entier" do
    bytes = image.write_to_buffer(".png")
    visit = visit_with(bytes)
    visit.save!
    assert_equal bytes, visit.reload.photos.first.download
  end

  test "accepte un fichier envoyé par un formulaire" do
    visit = new_visit
    visit.photos.attach(Rack::Test::UploadedFile.new(file_fixture("cafe.png"), "image/png"))
    assert visit.save, visit.errors.full_messages.to_sentence
    assert_equal file_fixture("cafe.png").binread, visit.reload.photos.first.download
  end

  test "refuse un contenu qui n'est pas une image, quel que soit le type annoncé" do
    visit = visit_with("du texte", "a.png", "image/png")
    assert_photo_error visit, :unsupported_format
    assert_photo_error visit_with("", "a.png", "image/png"), :invalid_image
  end

  test "refuse SVG, GIF et PDF, même annoncés ou nommés comme une image acceptée" do
    svg = %(<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><script>1</script></svg>)
    [ svg, "GIF89a\x01\x00\x01\x00\x00\x00\x00;", "%PDF-1.7\n" ].each do |content|
      [ [ "a.svg", "image/svg+xml" ], [ "a.png", "image/png" ], [ "a.jpg", "image/jpeg" ] ].each do |name, type|
        assert_photo_error visit_with(content, name, type), :unsupported_format
      end
    end
  end

  test "refuse une signature d'image sans image derrière" do
    assert_photo_error visit_with("\x89PNG\r\n\x1A\n<html></html>".b), :invalid_image
    assert_photo_error visit_with("\xFF\xD8\xFF\xE0<html></html>".b, "a.jpg", "image/jpeg"), :invalid_image
    assert_photo_error visit_with("RIFF\x10\x00\x00\x00WEBP<html></html>".b, "a.webp", "image/webp"), :invalid_image
  end

  test "refuse une image tronquée" do
    noise = Vips::Image.gaussnoise(300, 300).cast(:uchar)
    { "a.jpg" => "image/jpeg", "a.png" => "image/png", "a.webp" => "image/webp" }.each do |name, type|
      bytes = noise.write_to_buffer(File.extname(name))
      assert_photo_error visit_with(bytes.byteslice(0, bytes.bytesize / 2), name, type), :invalid_image
    end
  end

  test "limite le nombre de pixels, même pour un petit fichier" do
    bytes = Vips::Image.black(5001, 5000).write_to_buffer(".png")
    assert_operator bytes.bytesize, :<, 1.megabyte
    assert_photo_error visit_with(bytes), :too_many_pixels

    assert visit_with(Vips::Image.black(5000, 5000).write_to_buffer(".png")).valid?
  end

  test "limite la taille d'après le contenu lu, pas la taille annoncée" do
    visit = visit_with(image.write_to_buffer(".png") + "\0" * 5.megabytes)
    visit.photos.first.blob.byte_size = 1
    assert_photo_error visit, :too_large
  end

  test "refuse une image animée" do
    frames = Vips::Image.black(10, 10).join(Vips::Image.black(10, 10) + 200, :vertical).cast(:uchar).mutate { |i| i.set_type!(GObject::GINT_TYPE, "page-height", 10) }
    assert_photo_error visit_with(frames.webpsave_buffer, "a.webp", "image/webp"), :unsupported_format
  end

  test "refuse plus de 5 photos, y compris en plusieurs ajouts" do
    visit = new_visit
    3.times { visit.photos.attach(Array.new(2) { attachable(image.write_to_buffer(".png")) }) }
    assert_photo_error visit, :too_many
  end

  test "plusieurs ajouts : chaque photo est vérifiée" do
    visit = visit_with(image.write_to_buffer(".png"))
    visit.photos.attach(attachable("du texte"))
    assert_photo_error visit, :unsupported_format

    visit = visit_with("du texte")
    visit.photos.attach(attachable(image.write_to_buffer(".png")))
    assert_photo_error visit, :unsupported_format
  end

  test "un fichier déjà stocké est vérifié aussi, par blob ou par identifiant signé" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("du texte"), filename: "a.png", content_type: "image/png", identify: false)
    [ blob, blob.signed_id ].each do |source|
      visit = new_visit
      visit.photos.attach(source)
      assert_photo_error visit, :unsupported_format
    end

    good = ActiveStorage::Blob.create_and_upload!(io: file_fixture("cafe.png").open, filename: "cafe.png")
    [ good, good.signed_id ].each do |source|
      visit = new_visit
      visit.photos.attach(source)
      assert visit.valid?, visit.errors.full_messages.to_sentence
    end
  end

  test "une visite dont les photos n'ont pas changé ne les relit pas" do
    visit = visit_with(image.write_to_buffer(".png"))
    visit.save!
    visit = Visit.find(visit.id)
    without_vips { assert visit.update(comment: "Autre chose") }
  end

  test "ajouter ou retirer une photo renvoie la visite en modération" do
    visit = visits(:petit_cafe_alice)
    assert visit.revise(photos: [ attachable(image.write_to_buffer(".png")) ])
    assert_equal :pending, visit.reload.status
    assert_equal 1, visit.photos.count

    visit.approve!
    assert visit.revise(photos: [])
    assert_equal :pending, visit.reload.status
  end

  test "les messages existent dans les deux langues" do
    I18n.available_locales.each do |locale|
      %i[too_many too_large too_many_pixels unsupported_format invalid_image unverifiable].each do |key|
        assert I18n.exists?("activerecord.errors.models.visit.attributes.photos.#{key}", locale), "#{locale} #{key}"
      end
    end
  end

  test "les variantes appliquent l'orientation et retirent toutes les métadonnées" do
    visit = visit_with(geotagged_jpeg, "a.jpg", "image/jpeg")
    visit.save!
    original = Vips::Image.new_from_buffer(visit.photos.first.download, "")
    assert_includes original.get_fields, "exif-ifd3-GPSLatitude", "l'image de départ doit être géolocalisée"
    assert_equal [ 60, 30 ], [ original.width, original.height ]

    %i[thumb medium].each do |name|
      variant = visit.photos.first.variant(name).processed
      assert_equal "image/webp", variant.image.content_type
      result = Vips::Image.new_from_buffer(variant.download, "")

      assert_equal [ 30, 60 ], [ result.width, result.height ], "l'orientation doit être appliquée"
      assert_empty result.get_fields.grep(/exif|xmp|iptc|icc|orientation/)
      assert_no_match(/Exif|GPS|XMP/, variant.download)
    end
  end

  private

  def image
    Vips::Image.black(20, 10, bands: 3)
  end

  # 60 × 30, orientation 6 (à tourner de 90°), avec une position GPS.
  def geotagged_jpeg
    tagged = Vips::Image.black(60, 30, bands: 3).mutate do |i|
      i.set_type!(GObject::GINT_TYPE, "orientation", 6)
      i.set_type!(GObject::GSTR_TYPE, "exif-ifd3-GPSLatitude", "45/1 45/1 0/1")
      i.set_type!(GObject::GSTR_TYPE, "exif-ifd3-GPSLatitudeRef", "N")
    end
    tagged.write_to_buffer(".jpg")
  end

  def new_visit
    Visit.new(user: users(:alice), restaurant: restaurants(:nouveau), has_speculoos: false)
  end

  def attachable(bytes, name = "a.png", type = "image/png")
    { io: StringIO.new(bytes), filename: name, content_type: type }
  end

  def visit_with(...)
    new_visit.tap { |visit| visit.photos.attach(attachable(...)) }
  end

  def assert_photo_error(visit, key)
    assert_not visit.valid?
    assert visit.errors.of_kind?(:photos, key), "#{key} attendu, obtenu #{visit.errors.details[:photos]}"
    assert_not visit.save
    assert_not visit.persisted?
  end

  def without_vips
    check = Visit::PhotoCheck.singleton_class
    original = Visit::PhotoCheck.method(:vips_available?)
    check.define_method(:vips_available?) { false }
    yield
  ensure
    check.define_method(:vips_available?, original)
  end
end
