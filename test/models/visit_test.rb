require "test_helper"

class VisitTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  def new_visit(**attributes)
    Visit.new({ user: users(:alice), restaurant: restaurants(:nouveau), **rated }.merge(attributes))
  end

  test "une visite simple est valide" do
    assert new_visit.valid?
  end

  test "l'accompagnement doit être renseigné" do
    [ nil, "", "gâteau" ].each do |accompaniment|
      visit = new_visit(accompaniment: accompaniment)
      assert_not visit.valid?
      assert_equal [ "Choisis ce qui accompagnait ta boisson." ], visit.errors.full_messages
    end
  end

  test "les questions sont facultatives : aucune, une ou toutes" do
    assert new_visit(enthusiasm: nil, welcome: nil, ending: nil).valid?
    assert new_visit(enthusiasm: "0", welcome: "", ending: "2", atmosphere: "1", attentiveness: "2").valid?
  end

  test "une réponse vaut de 0 à 2, sur la nouvelle échelle" do
    [ 3, -1, "abc", "1.5", 10**30 ].each do |answer|
      visit = new_visit(attentiveness: answer)
      assert_not visit.valid?
      assert_equal [ "Les petits soins n'a pas une réponse valable" ], visit.errors.full_messages, answer.inspect
    end
    assert_equal Scoring::ANSWER_SCALE, new_visit.answer_scale
  end

  test "l'ancienne échelle : ses réponses restent, sans être revérifiées ; en répondre efface les anciennes" do
    visit = counted_visit(users(:alice), restaurants(:nouveau))
    visit.update_columns(answer_scale: 1, enthusiasm: 3, welcome: 3, ending: 0, atmosphere: nil, attentiveness: nil)
    assert visit.reload.valid?

    assert visit.revise({ comment: "Précision" }) # sans réponse : les anciennes restent
    assert_equal [ 1, 3 ], visit.reload.values_at(:answer_scale, :enthusiasm)

    assert visit.revise({ welcome: 2 }) # une réponse : la nouvelle échelle, les autres questions à refaire
    assert_equal [ 2, nil, 2, nil ], visit.reload.values_at(:answer_scale, :enthusiasm, :welcome, :ending)
  end

  test "la visite garde l'équipe de son auteur à sa création" do
    stop = new_visit(team: "love")
    stop.save!
    assert_equal "stop", stop.team

    users(:alice).update_columns(team: "love")
    love = new_visit(user: users(:alice).reload, restaurant: restaurants(:bistrot))
    love.save!
    add_photo_record(stop)
    assert stop.revise({ comment: "Autre chose" })
    assert_equal [ "stop", "love" ], [ stop.reload.team, love.reload.team ]
    assert_raises(ActiveRecord::ReadonlyAttributeError) { stop.team = "love" }
  end

  test "sans équipe, pas de nouvelle visite" do
    users(:alice).update_columns(team: nil)
    assert_not new_visit.valid?
  end

  test "une ancienne visite, sans réponses ni équipe, se modère et se modifie" do
    visit = visits(:petit_cafe_en_attente)
    visit.approve!
    visit.reject!
    add_photo_record(visit)
    assert visit.revise({ comment: "Précision" })
    assert_not visit.revise({ comment: "Précision", enthusiasm: 5 })
    assert_equal [ "L'envie n'a pas une réponse valable" ], visit.errors.full_messages
    assert visit.reload.revise(rated), -> { visit.errors.full_messages.inspect }
    assert_nil visit.reload.team
    assert_equal Scoring::ANSWER_SCALE, visit.answer_scale
  end

  test "une photo au moins : à la création, et après modification" do
    visit = new_visit(accompaniment: nil)
    assert_not visit.submit
    assert_equal [ "Choisis ce qui accompagnait ta boisson.", "Ajoute au moins une photo de ta boisson." ], visit.errors.full_messages
    assert_not visit.persisted?

    visit = visits(:petit_cafe_alice)
    assert_not visit.revise({ comment: "Ancienne visite sans photo" })
    assert visit.errors.of_kind?(:base, :photo_missing)
    assert_equal "Un carré de chocolat noir, parfait.", visit.reload.comment

    first, last = Array.new(2) { add_photo_record(visit) }
    assert visit.revise({}, removed_photo_ids: [ first.id ])
    visit.reload.approve!
    assert_not visit.revise({}, removed_photo_ids: [ last.id ])
    assert_equal [ last ], visit.reload.ordered_photos
    assert_equal :approved, visit.status
  end

  test "deux modifications simultanées ne retirent pas toutes les photos" do
    visit = visits(:petit_cafe_alice)
    first, last = Array.new(2) { add_photo_record(visit) }
    stale = Visit.find(visit.id)
    stale.photos_attachments.load
    assert visit.revise({}, removed_photo_ids: [ first.id ])
    assert_not stale.revise({}, removed_photo_ids: [ last.id ])
    assert_equal [ last ], visit.reload.ordered_photos
  end

  test "earning : validée, avec une équipe, un jour, une photo, dans un restaurant publié ; remplacée ou non" do
    visit = counted_visit(users(:alice), restaurants(:nouveau))
    assert_equal [ visit ], Visit.earning
    Visit.where(id: visit.id).update_all(replaced: true, enthusiasm: nil)
    assert_equal [ visit ], Visit.earning
    { moderated: false, team: nil, visited_on: nil }.each do |attribute, value|
      Visit.transaction(requires_new: true) do
        Visit.where(id: visit.id).update_all(attribute => value)
        assert_empty Visit.earning, attribute
        raise ActiveRecord::Rollback
      end
    end
    restaurants(:nouveau).update_columns(moderated: false)
    assert_empty Visit.earning
    restaurants(:nouveau).update_columns(moderated: true)
    visit.ordered_photos.sole.destroy!
    assert_empty Visit.earning
    assert visit.reload.moderated?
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

  test "le commentaire est normalisé, une fin de ligne compte pour un caractère" do
    assert_equal "Un\ndeux", new_visit(comment: " Un\r\ndeux \r\n").comment
    assert_nil new_visit(comment: "  ").comment
    assert new_visit(comment: "a\r\n" * 499 + "b").valid?
  end

  test "une visite par personne, restaurant et jour : refusée clairement, et garantie par la base" do
    first = new_visit(restaurant: restaurants(:bistrot))
    first.save!
    assert_equal Visit.today, first.visited_on

    again = new_visit(restaurant: restaurants(:bistrot))
    assert_not again.valid?
    assert_equal [ "Tu as déjà ajouté une visite ici aujourd'hui : une seule compte par jour et par restaurant. Modifie plutôt celle-là, depuis «\u00a0Mes visites\u00a0»." ], again.errors.full_messages
    assert_raises(ActiveRecord::RecordNotUnique) { again.save!(validate: false) }

    assert new_visit(restaurant: restaurants(:nouveau)).valid?
    travel 1.day { assert new_visit(restaurant: restaurants(:bistrot)).valid? }
    assert_raises(ActiveRecord::ReadonlyAttributeError) { first.visited_on = Date.tomorrow }
  end

  test "le jour d'une visite est celui de Paris" do
    travel_to Time.utc(2026, 12, 5, 23, 30) do # 0 h 30 à Paris
      assert_equal Date.new(2026, 12, 6), Visit.today
      visit = new_visit
      visit.save!
      assert_equal Date.new(2026, 12, 6), visit.visited_on
    end
  end

  test "submit : la seconde visite du jour, passée entre la vérification et l'écriture, est refusée sans erreur" do
    require_vips
    visit = new_visit(restaurant: restaurants(:bistrot))
    with_method(Visit, :one_a_day, -> { }) do
      Visit.create!(user: users(:alice), restaurant: restaurants(:bistrot), **rated)
      assert_no_difference [ "Visit.count", "ActiveStorage::Blob.count" ] do
        perform_enqueued_jobs(only: [ PurgePhotoJob, ActiveStorage::PurgeJob ]) { assert_not visit.submit(new_photos: [ upload ]) }
      end
    end
    assert_equal [ :already_today ], visit.errors.details[:base].pluck(:error)
    assert visit.new_record?
  end

  test "visible_to : visites validées pour tous, les siennes pour l'auteur, tout pour un admin" do
    pending = visits(:petit_cafe_en_attente)
    assert_not_includes Visit.visible_to(nil), pending
    assert_not_includes Visit.visible_to(users(:alice)), pending
    assert_includes Visit.visible_to(users(:bob)), pending
    assert_includes Visit.visible_to(users(:diane)), pending

    assert_includes Visit.visible_to(nil), visits(:petit_cafe_bob)
    assert_includes Visit.visible_to(users(:alice)), visits(:petit_cafe_bob)

    pending.reject!
    assert_not_includes Visit.visible_to(users(:alice)), pending
    assert_includes Visit.visible_to(users(:bob)), pending
  end

  test "status" do
    visit = visits(:petit_cafe_en_attente)
    assert_equal :pending, visit.status
    visit.reject!
    assert_equal :rejected, visit.status
    visit.approve!
    assert_equal :approved, visit.status
  end

  test "revise renvoie en modération une visite validée ou refusée, si elle change" do
    visit = visits(:petit_cafe_alice)
    add_photo_record(visit)
    assert visit.revise({ comment: visit.comment })
    assert_equal :approved, visit.reload.status

    assert visit.revise({ comment: "Finalement, rien" })
    assert_equal :pending, visit.reload.status

    visit.reject!
    assert visit.revise(rated)
    assert_equal :pending, visit.reload.status
  end

  test "revise invalide ne change rien" do
    visit = visits(:petit_cafe_alice)
    assert_not visit.revise({ comment: "a" * 1001 })
    assert_equal :approved, visit.reload.status
  end

  test "revise tient compte d'une validation survenue après le chargement" do
    loaded_by_author = visits(:petit_cafe_en_attente)
    add_photo_record(loaded_by_author)
    Visit.find(loaded_by_author.id).approve!

    assert loaded_by_author.revise({ comment: "Contenu jamais relu" })
    assert_equal :pending, loaded_by_author.reload.status
  end
end
