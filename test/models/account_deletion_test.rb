require "test_helper"

# Ce que supprimer un compte emporte, et ce qui reste.
class AccountDeletionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "visites de tous les états, photos, réactions et connexions disparaissent" do
    alice = users(:alice)
    validated = visits(:petit_cafe_alice)
    pending = Visit.create!(user: alice, restaurant: restaurants(:nouveau), **rated)
    rejected = Visit.create!(user: alice, restaurant: restaurants(:nouveau), rejected_at: Time.current, **rated)
    blobs = [ validated, pending, rejected ].map { |visit| add_photo_record(visit).blob_id }
    PhotoReport.report(validated.reload.ordered_photos.first, users(:bob))
    Reaction.set(validated, users(:diane), "👍")
    Reaction.set(visits(:petit_cafe_bob), alice, "😄")
    UserSession.start(alice)
    bobs = add_photo_record(visits(:petit_cafe_bob))

    assert_enqueued_jobs(3, only: PurgePhotoJob) { alice.delete_account! }
    assert_equal blobs.sort, enqueued_jobs.filter_map { |job| job["arguments"].first if job["job_class"] == "PurgePhotoJob" }.sort

    assert_empty Visit.where(user_id: alice.id)
    assert_empty Reaction.where(user_id: alice.id)
    assert_empty Reaction.where(reactable_type: "Visit", reactable_id: [ validated.id, pending.id, rejected.id ])
    assert_empty Reaction.orphaned
    assert_empty UserSession.where(user_id: alice.id)
    assert_empty PhotoReport.all
    assert_equal [ bobs ], ActiveStorage::Attachment.all
  end

  test "restaurants ajoutés et signalements restent, sans auteur" do
    added = %i[nouveau en_attente].map { |name| restaurants(name).tap { |restaurant| restaurant.update!(user: users(:alice)) } }
    added << Restaurant.create!(name: "Refusé", address: "Ici", latitude: 1, longitude: 1, user: users(:alice), rejected_at: Time.current)
    states = added.map(&:status)
    visit = counted_visit(users(:bob), restaurants(:nouveau))
    report = PhotoReport.report(add_photo_record(visits(:petit_cafe_bob)), users(:alice))

    users(:alice).delete_account!
    added.each(&:reload)
    assert_equal [ nil ] * 3, added.map(&:user)
    assert_equal states, added.map(&:status)
    assert Visit.exists?(visit.id)
    assert_nil report.reload.user_id
    assert_equal 1, PhotoReport.count
  end

  test "le journal garde des identifiants, ni pseudo ni adresse" do
    ModerationAction.record!("approve", visits(:petit_cafe_alice), admin: users(:diane))
    ModerationAction.record!("suspend", users(:alice))
    assert_no_changes(-> { ModerationAction.order(:id).map(&:attributes) }) { users(:alice).delete_account! }
    assert_equal %w[action admin_id created_at id subject_id subject_type], ModerationAction.column_names.sort
    assert_equal [ nil, nil ], ModerationAction.order(:id).map(&:subject)
    ModerationAction.all.each { |action| assert_no_match(/alice|example\.com/, action.attributes.to_s) }
  end

  test "les notes du restaurant et le grand match se recalculent" do
    stops = Array.new(2) { |n| member("stop", "stop#{n}") } << users(:alice)
    loves = Array.new(3) { |n| member("love", "love#{n}") }
    (stops + loves).each { |user| counted_visit(user, restaurants(:nouveau)) }
    match = -> { Match.for([ restaurants(:nouveau) ])[restaurants(:nouveau).id] }
    assert_equal "stop", match.call.advantage
    assert_equal 3, Match.global.count("stop")

    users(:alice).delete_account!
    [ match.call, Match.global ].each do |after|
      assert_equal [ 2, 3 ], [ after.count("stop"), after.count("love") ]
      assert_nil after.score("stop")
      assert_nil after.advantage
    end
  end

  test "ses visites ne se remplacent pas entre elles en partant, une seule visite supprimée si" do
    older, latest = [ 2, 1 ].map { |days| Visit.create!(user: users(:alice), restaurant: restaurants(:nouveau), created_at: days.days.ago, **rated) }
    latest.update_columns(moderated: true) # validée par une version d'avant cette règle
    latest.reload.destroy!
    assert older.reload.replaced?

    with_method(Visit, :replace_older_visits, -> { raise "remplacée" }) { users(:alice).delete_account! }
    assert_not Visit.exists?(older.id)
  end

  test "les fichiers partent par le job, même si le stockage est d'abord en panne" do
    require_vips
    photo = add_photos(visits(:petit_cafe_alice)).sole
    blob = photo.blob
    with_method(ActiveStorage::Service::DiskService, :delete, ->(*) { raise IOError, "panne" }) do
      users(:alice).delete_account!
      assert_not User.exists?(users(:alice).id)
      perform_enqueued_jobs(only: PurgePhotoJob, at: Time.current)
    end
    assert ActiveStorage::Blob.exists?(blob.id), "la base sait encore quoi supprimer"

    perform_enqueued_jobs(only: PurgePhotoJob)
    assert_not ActiveStorage::Blob.exists?(blob.id)
    assert_not stored?(blob)
    assert_empty ActiveStorage::VariantRecord.all
  end

  test "dernier admin ou compte suspendu : refusé, sauf par l'équipe pour le compte suspendu" do
    assert users(:diane).last_admin?
    assert_raises(User::LastAdminError) { users(:diane).delete_account! }
    users(:alice).suspend!
    assert_raises(ActiveRecord::RecordNotFound) { users(:alice).delete_account(FIXTURE_PASSWORD) }
    assert User.exists?(users(:alice).id)
    users(:alice).delete_account!
    assert_not User.exists?(users(:alice).id)

    users(:bob).update!(admin: true)
    assert_not users(:diane).last_admin?
    users(:diane).delete_account!
    assert users(:bob).last_admin?
  end

  test "mot de passe changé après la première vérification : rien n'est supprimé" do
    alice = User.find(users(:alice).id)
    alice.define_singleton_method(:lock_after_admins) do
      User.find(id).update!(password: "tout-nouveau")
      super()
    end
    assert_no_difference([ "User.count", "Visit.count", "Reaction.count" ]) { assert_equal false, alice.delete_account(FIXTURE_PASSWORD) }
    assert alice.errors.include?(:password_challenge)
    assert alice.delete_account("tout-nouveau")
    assert_not User.exists?(alice.id)
  end

  test "mauvais mot de passe : aucun verrou n'est pris" do
    alice = users(:alice)
    alice.define_singleton_method(:lock_after_admins) { raise "verrouillé" }
    assert_equal false, alice.delete_account("mauvais")
  end

  test "compte déjà supprimé : introuvable, pour tout ce qu'une requête en cours ferait encore" do
    alice, photo = User.find(users(:alice).id), add_photo_record(visits(:petit_cafe_bob))
    User.find(alice.id).delete_account!
    [
      -> { alice.delete_account! }, -> { alice.delete_account(FIXTURE_PASSWORD) }, -> { alice.change_password(current: FIXTURE_PASSWORD, password: "tout-nouveau", password_confirmation: "tout-nouveau") },
      -> { alice.choose_team("love") }, -> { UserSession.start(alice) }, -> { Reaction.set(visits(:petit_cafe_bob), alice, "👍") },
      -> { PhotoReport.report(photo, alice) }, -> { alice.restaurants.new(name: "Encore", address: "Ici", latitude: 1, longitude: 1).submit }
    ].each_with_index do |action, n|
      assert_raises(ActiveRecord::RecordNotFound, n.to_s) { ActiveRecord::Base.transaction(requires_new: true) { action.call } }
    end
    assert_empty UserSession.all
    assert_empty PhotoReport.all
  end
end
