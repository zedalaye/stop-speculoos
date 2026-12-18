require "test_helper"

# Déplacer une visite vers un autre restaurant, ou fusionner un restaurant en double avec un
# autre (ses visites y vont, puis il est supprimé) : pour les admins, dans une transaction,
# journalisé, en respectant une visite par compte, restaurant et jour.
class Admin::MoveAndMergeTest < ActionDispatch::IntegrationTest
  setup do
    @good = restaurants(:en_attente) # « Le Pas Encore », en attente, 43,604 / 1,444
    @good.update!(moderated: true)
    @duplicate = Restaurant.create!(name: "Le Pas  Encore", address: "5 rue des Arts, 31000 Toulouse", latitude: 43.6041, longitude: 1.4441, user: users(:bob))
    @far = Restaurant.create!(name: "Le Pas Encore Loin", address: "Metz", latitude: 49.1, longitude: 6.2, moderated: true)
  end

  test "réservé aux admins : connexion demandée, 404 pour un compte ordinaire" do
    visit = counted_visit(users(:bob), @duplicate, moderated: false)
    requests = -> {
      get move_admin_visit_path(visit)
      yield_response
      patch move_admin_visit_path(visit), params: { restaurant_id: @good.id, version: visit.review_version }
      yield_response
      get merge_admin_restaurant_path(@duplicate)
      yield_response
      patch merge_admin_restaurant_path(@duplicate), params: { restaurant_id: @good.id, version: @duplicate.review_version }
      yield_response
    }
    @expected = ->(response) { assert_redirected_to sign_in_path }
    requests.call
    sign_in_as users(:bob)
    @expected = ->(response) { assert_response :not_found }
    requests.call
    assert_equal @duplicate, visit.reload.restaurant
    assert Restaurant.exists?(@duplicate.id)
  end

  test "choix du restaurant : doublons possibles et proches d'abord, puis la recherche par nom ; jamais un refusé ni lui-même" do
    near = Restaurant.create!(name: "Autre Café", address: "Toulouse", latitude: 43.608, longitude: 1.444, moderated: true) # 440 m
    rejected = Restaurant.create!(name: "Le Pas Encore", address: "Toulouse", latitude: 43.604, longitude: 1.444, rejected_at: Time.current)
    visit = counted_visit(users(:bob), @duplicate, moderated: false)

    sign_in_as users(:diane)
    get move_admin_visit_path(visit)
    assert_response :success
    assert_equal [ @good, near ].map { |r| "target_restaurant_#{r.id}" }, css_select("#move-suggested li").pluck("id")
    assert_select "#target_restaurant_#{@good.id} .duplicate-badge", "Doublon possible"
    assert_select "#target_restaurant_#{near.id} .duplicate-badge", count: 0
    assert_select "#target_restaurant_#{near.id}", /à 430 m/
    assert_select "#move-found", count: 0
    assert_select "form[action=?] input[name=restaurant_id][value=?]", move_admin_visit_path(visit), @good.id.to_s
    assert_select "form[action=?][data-turbo-confirm=?]", move_admin_visit_path(visit), "Déplacer la visite vers « Le Pas Encore » ?"

    get move_admin_visit_path(visit, q: "pas encore")
    assert_equal [ "target_restaurant_#{@far.id}" ], css_select("#move-found li").pluck("id")
    assert_select "#target_restaurant_#{@far.id}", /à \d+,\d km/
    assert_select "#target_restaurant_#{rejected.id}", count: 0
    assert_select "#target_restaurant_#{@duplicate.id}", count: 0
    get move_admin_visit_path(visit, q: "introuvable")
    assert_select "#move-found", /Aucun restaurant trouvé/

    get merge_admin_restaurant_path(@duplicate)
    assert_response :success
    assert_select "#merged-restaurant", /Sa visite ira dans le restaurant choisi, puis ce restaurant sera supprimé/
    assert_select "form[action=?][data-turbo-confirm=?]", merge_admin_restaurant_path(@duplicate), "Déplacer sa visite vers « Le Pas Encore » et supprimer ce restaurant ?"
  end

  test "déplacer une visite : elle garde son état, journalisée" do
    visit = counted_visit(users(:bob), @duplicate, moderated: false)
    sign_in_as users(:diane)
    assert_difference -> { ModerationAction.where(action: "move").count } do
      patch move_admin_visit_path(visit), params: { restaurant_id: @good.id, version: visit.review_version }
    end
    assert_redirected_to admin_visits_path
    assert_equal "Visite déplacée vers « Le Pas Encore ».", flash[:notice]
    assert_equal [ @good, :pending ], [ visit.reload.restaurant, visit.status ]
    line = ModerationAction.last
    assert_equal [ "move", visit, users(:diane) ], [ line.action, line.subject, line.admin ]
    assert Restaurant.exists?(@duplicate.id), "le restaurant de départ reste"
  end

  test "déplacer : une visite par compte, restaurant et jour, sinon rien ne bouge et le message le dit" do
    visit = counted_visit(users(:bob), @duplicate, moderated: false)
    counted_visit(users(:bob), @good) # le même jour
    sign_in_as users(:diane)
    assert_no_difference -> { ModerationAction.count } do
      patch move_admin_visit_path(visit), params: { restaurant_id: @good.id, version: visit.review_version }
    end
    assert_redirected_to move_admin_visit_path(visit)
    assert_equal "Rien n'est déplacé : bob a déjà une visite le #{I18n.l(Visit.today, format: :visit)} dans « Le Pas Encore » (une visite par compte, restaurant et jour).", flash[:alert]
    assert_equal @duplicate, visit.reload.restaurant

    # Un autre jour, ou une visite sans compte : pas de conflit.
    guest = guest_in(@duplicate)
    patch move_admin_visit_path(guest), params: { restaurant_id: @good.id, version: guest.review_version }
    assert_equal @good, guest.reload.restaurant
  end

  test "déplacer : visite changée depuis l'affichage, même restaurant ou restaurant refusé, rien ne bouge" do
    visit = counted_visit(users(:bob), @duplicate, moderated: false)
    seen = visit.review_version
    visit.update!(comment: "Changé")
    sign_in_as users(:diane)
    patch move_admin_visit_path(visit), params: { restaurant_id: @good.id, version: seen }
    assert_match(/a changé/, flash[:alert])
    patch move_admin_visit_path(visit), params: { restaurant_id: @duplicate.id, version: visit.review_version }
    assert_equal "La visite est déjà dans ce restaurant.", flash[:alert]
    @good.reject!
    patch move_admin_visit_path(visit), params: { restaurant_id: @good.id, version: visit.review_version }
    assert_equal "Ce restaurant est refusé : choisis-en un autre.", flash[:alert]
    assert_equal @duplicate, visit.reload.restaurant
    assert_equal 0, ModerationAction.count

    patch move_admin_visit_path(visit), params: { restaurant_id: 0, version: visit.review_version }
    assert_response :not_found
  end

  test "fusionner : toutes les visites vont dans l'autre restaurant, quel que soit leur état, puis le doublon est supprimé" do
    pending = counted_visit(users(:bob), @duplicate, moderated: false)
    rejected = counted_visit(users(:alice), @duplicate, moderated: false, rejected_at: Time.current)
    approved = counted_visit(users(:diane), @duplicate)
    guest = guest_in(@duplicate)
    Reaction.create!(user: users(:alice), reactable: @duplicate, emoji: Reaction::ALLOWED_EMOJIS.first)

    sign_in_as users(:diane)
    assert_difference -> { Restaurant.count }, -1 do
      assert_difference -> { ModerationAction.count }, 5 do
        patch merge_admin_restaurant_path(@duplicate), params: { restaurant_id: @good.id, version: @duplicate.review_version }
      end
    end
    assert_redirected_to admin_restaurants_path
    assert_equal "Restaurant fusionné avec « Le Pas Encore » : ses visites y sont, le doublon est supprimé.", flash[:notice]
    assert_not Restaurant.exists?(@duplicate.id)
    assert_not Reaction.exists?(reactable_type: "Restaurant", reactable_id: @duplicate.id)
    assert_equal [ [ @good, :pending ], [ @good, :rejected ], [ @good, :approved ], [ @good, :approved ] ],
      [ pending, rejected, approved, guest ].map { |visit| visit.reload; [ visit.restaurant, visit.status ] }
    assert_equal [ "move", "move", "move", "move", "merge" ], ModerationAction.order(:id).last(5).map(&:action)
    assert_equal [ "Restaurant", @duplicate.id ], [ ModerationAction.last.subject_type, ModerationAction.last.subject_id ]
  end

  test "fusionner : le lieu Google du doublon passe au restaurant gardé s'il n'en a pas" do
    @duplicate.update!(google_place_id: "ChIJ_doublon")
    sign_in_as users(:diane)
    patch merge_admin_restaurant_path(@duplicate), params: { restaurant_id: @good.id, version: @duplicate.review_version }
    assert_equal "ChIJ_doublon", @good.reload.google_place_id

    other = Restaurant.create!(name: "Le Pas Encore", address: "Toulouse", latitude: 43.604, longitude: 1.444, google_place_id: "ChIJ_autre")
    patch merge_admin_restaurant_path(other), params: { restaurant_id: @good.id, version: other.review_version }
    assert_equal "ChIJ_doublon", @good.reload.google_place_id
  end

  test "fusionner : un conflit d'un même jour arrête tout, rien n'est supprimé" do
    moved = counted_visit(users(:alice), @duplicate, moderated: false)
    other = counted_visit(users(:bob), @duplicate, moderated: false)
    counted_visit(users(:bob), @good)

    sign_in_as users(:diane)
    assert_no_difference [ "Restaurant.count", "ModerationAction.count" ] do
      patch merge_admin_restaurant_path(@duplicate), params: { restaurant_id: @good.id, version: @duplicate.review_version }
    end
    assert_redirected_to merge_admin_restaurant_path(@duplicate)
    assert_match(/Rien n'est déplacé : bob a déjà une visite le/, flash[:alert])
    assert_equal [ @duplicate, @duplicate ], [ moved, other ].map { |visit| visit.reload.restaurant }
  end

  test "fusionner : un restaurant changé depuis l'affichage arrête tout" do
    sign_in_as users(:diane)
    seen = @duplicate.review_version
    @duplicate.update!(name: "Renommé")
    patch merge_admin_restaurant_path(@duplicate), params: { restaurant_id: @good.id, version: seen }
    assert_match(/ont changé/, flash[:alert])
    assert Restaurant.exists?(@duplicate.id)
  end

  test "fusionner : vers lui-même ou vers un restaurant refusé, rien ne se passe ; sans journal, rien non plus" do
    visit = counted_visit(users(:bob), @duplicate, moderated: false)
    sign_in_as users(:diane)
    patch merge_admin_restaurant_path(@duplicate), params: { restaurant_id: @duplicate.id, version: @duplicate.review_version }
    assert_equal "C'est le même restaurant.", flash[:alert]
    @far.reject!
    patch merge_admin_restaurant_path(@duplicate), params: { restaurant_id: @far.id, version: @duplicate.review_version }
    assert_equal "Ce restaurant est refusé : choisis-en un autre.", flash[:alert]
    with_failing_journal do
      patch merge_admin_restaurant_path(@duplicate), params: { restaurant_id: @good.id, version: @duplicate.review_version }
    end
    assert Restaurant.exists?(@duplicate.id)
    assert_equal @duplicate, visit.reload.restaurant
    assert_equal 0, ModerationAction.count
  end

  test "la dernière visite validée du compte remplace les plus anciennes, venues du doublon comprises" do
    old = counted_visit(users(:bob), @duplicate, created_at: 3.days.ago, visited_on: 3.days.ago.to_date)
    recent = counted_visit(users(:bob), @good, created_at: 1.day.ago, visited_on: 1.day.ago.to_date)
    sign_in_as users(:diane)
    patch merge_admin_restaurant_path(@duplicate), params: { restaurant_id: @good.id, version: @duplicate.reload.review_version }
    assert_equal [ true, false ], [ old.reload.replaced, recent.reload.replaced ]
  end

  test "depuis la liste des refusés, on y revient" do
    @duplicate.reject!
    visit = counted_visit(users(:bob), @duplicate, moderated: false, rejected_at: Time.current)
    sign_in_as users(:diane)
    get move_admin_visit_path(visit, from: "rejected")
    assert_select "form[action=?] input[name=from][value=rejected]", move_admin_visit_path(visit)
    patch move_admin_visit_path(visit), params: { restaurant_id: @good.id, version: visit.review_version, from: "rejected" }
    assert_redirected_to admin_rejected_path
    patch merge_admin_restaurant_path(@duplicate), params: { restaurant_id: @good.id, version: @duplicate.reload.review_version, from: "rejected" }
    assert_redirected_to admin_rejected_path
  end

  test "les liens sont dans les files, le nom des restaurants échappé, et tout est traduit" do
    visit = counted_visit(users(:bob), @duplicate, moderated: false)
    @far.update!(name: "<script>alert(1)</script>")
    sign_in_as users(:diane)
    get admin_visits_path
    assert_select "#moderation_visit_#{visit.id} a.move-link[href=?]", move_admin_visit_path(visit), "Déplacer cette visite vers…"
    assert_select "#new_restaurant_#{@duplicate.id} a.merge-link[href=?]", merge_admin_restaurant_path(@duplicate), "Fusionner avec le restaurant…"
    get admin_restaurants_path
    assert_select "#restaurant_#{@duplicate.id} a.merge-link[href=?]", merge_admin_restaurant_path(@duplicate)

    [ move_admin_visit_path(visit, q: "script"), merge_admin_restaurant_path(@duplicate, q: "script") ].each do |path|
      get path, headers: { "Accept-Language" => "en" }
      assert_response :success
      assert_select "main script", count: 0
      assert_no_match(/translation[ _]missing/i, response.body)
    end
  end

  private

  # Visite sans compte, validée, dans un restaurant qui ne l'accepterait pas aujourd'hui (en attente).
  def guest_in(restaurant)
    guest_visit("love", @far).tap { |visit| visit.update_column(:restaurant_id, restaurant.id) }
  end

  def yield_response
    @expected.call(response)
  end
end
