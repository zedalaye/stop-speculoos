require "test_helper"

class VisitTest < ActiveSupport::TestCase
  def new_visit(**attributes)
    Visit.new({ user: users(:alice), restaurant: restaurants(:nouveau), has_speculoos: false }.merge(attributes))
  end

  def photo(name = "cafe.png", content_type: "image/png")
    { io: file_fixture(name).open, filename: name, content_type: content_type }
  end

  test "une visite simple est valide" do
    assert new_visit.valid?
  end

  test "has_speculoos doit être renseigné" do
    visit = new_visit(has_speculoos: nil)
    assert_not visit.valid?
    assert visit.errors.of_kind?(:has_speculoos, :inclusion)
  end

  test "le commentaire est limité à 1000 caractères" do
    assert new_visit(comment: "a" * 1000).valid?
    assert_not new_visit(comment: "a" * 1001).valid?
  end

  test "une visite appartient à un utilisateur et à un restaurant" do
    assert_not new_visit(user: nil).valid?
    assert_not new_visit(restaurant: nil).valid?
  end

  test "scopes moderated, pending_moderation et recent" do
    assert_includes Visit.pending_moderation, visits(:petit_cafe_en_attente)
    assert_not_includes Visit.moderated, visits(:petit_cafe_en_attente)

    newest = new_visit
    newest.save!
    assert_equal newest, Visit.recent.first
  end

  test "approve! publie la visite, reject! la retire de la file et de la fiche" do
    visit = visits(:petit_cafe_en_attente)

    visit.reject!
    assert visit.rejected?
    assert_not visit.moderated?
    assert_not_includes Visit.pending_moderation, visit
    assert_not_includes Visit.moderated, visit

    visit.approve!
    assert visit.moderated?
    assert_not visit.rejected?
    assert_includes Visit.moderated, visit
  end

  test "review_version change avec le contenu" do
    visit = visits(:petit_cafe_en_attente)
    assert_changes -> { visit.reload.review_version } do
      visit.update!(comment: "Autre chose")
    end
  end

  test "accepte une photo PNG" do
    visit = new_visit
    visit.photos.attach(photo)
    assert visit.valid?, visit.errors.full_messages.to_sentence
  end

  test "refuse un fichier qui n'est pas une image" do
    visit = new_visit
    visit.photos.attach(photo("notes.txt", content_type: "text/plain"))
    assert_not visit.valid?
    assert_includes visit.errors[:photos], "must be a PNG, JPG, JPEG or WEBP"
  end

  test "refuse plus de 5 photos, y compris à la création" do
    visit = new_visit
    visit.photos.attach(Array.new(6) { photo })
    assert_not visit.valid?
    assert_includes visit.errors[:photos], "maximum 5 photos allowed"
  end

  test "refuse une photo de plus de 5 Mo" do
    visit = new_visit
    visit.photos.attach(photo)
    visit.photos.first.blob.byte_size = 5.megabytes + 1
    assert_not visit.valid?
    assert_includes visit.errors[:photos], "must be less than 5MB"
  end
end
