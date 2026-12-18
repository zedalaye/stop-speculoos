require "test_helper"

# Visites et restaurants refusés, non supprimés : un admin les retrouve et les remet en attente.
# La visite d'un restaurant refusé se déplace d'abord.
class Admin::RejectedTest < ActionDispatch::IntegrationTest
  setup do
    @restaurant = restaurants(:en_attente)
    @restaurant.reject!
    @visit = counted_visit(users(:bob), restaurants(:nouveau), moderated: false, rejected_at: 1.hour.ago)
  end

  test "réservé aux admins" do
    get admin_rejected_path
    assert_redirected_to sign_in_path
    patch restore_admin_visit_path(@visit), params: { version: @visit.review_version }
    assert_redirected_to sign_in_path

    sign_in_as users(:bob)
    get admin_rejected_path
    assert_response :not_found
    patch restore_admin_visit_path(@visit), params: { version: @visit.review_version }
    assert_response :not_found
    patch restore_admin_restaurant_path(@restaurant), params: { version: @restaurant.review_version }
    assert_response :not_found
    assert_equal [ :rejected, :rejected ], [ @visit.reload.status, @restaurant.reload.status ]
  end

  test "la liste montre les refusés, les plus récents d'abord, avec la date de suppression des visites sans compte" do
    guest = guest_visit("love", restaurants(:nouveau), moderated: false, rejected_at: 2.days.ago)
    in_rejected = counted_visit(users(:alice), @restaurant, moderated: false, rejected_at: Time.current)
    pending = counted_visit(users(:alice), restaurants(:nouveau), moderated: false)

    sign_in_as users(:diane)
    get admin_rejected_path
    assert_response :success
    assert_select "#moderation-tabs a[href=?]", admin_rejected_path, "Refusés"
    assert_equal [ in_rejected, @visit, guest ].map { |visit| "rejected_visit_#{visit.id}" }, css_select("#rejected-visits article").pluck("id")
    assert_select "#rejected_visit_#{pending.id}", count: 0
    assert_select "#rejected_restaurant_#{@restaurant.id}", /1 visite/
    assert_select "#rejected_visit_#{guest.id} .purge-date", "supprimée le #{I18n.l((guest.rejected_at + 30.days).to_date, format: :visit)}"
    assert_select "#rejected_visit_#{@visit.id} .purge-date", count: 0

    # Dans un restaurant refusé : déplacer d'abord, pas de « Remettre en attente ».
    assert_select "#rejected_visit_#{in_rejected.id} .rejected-restaurant", /déplace la visite vers le bon restaurant/
    assert_select "#rejected_visit_#{in_rejected.id} form[action=?]", restore_admin_visit_path(in_rejected), count: 0
    assert_select "#rejected_visit_#{in_rejected.id} a.move-link[href=?]", move_admin_visit_path(in_rejected, from: "rejected")
    assert_select "#rejected_visit_#{@visit.id} form[action=?] button", restore_admin_visit_path(@visit), "Remettre en attente"
    assert_select "#rejected_restaurant_#{@restaurant.id} form[action=?] button", restore_admin_restaurant_path(@restaurant), "Remettre en attente"
    assert_select "#rejected_restaurant_#{@restaurant.id} a.merge-link[href=?]", merge_admin_restaurant_path(@restaurant, from: "rejected")

    get admin_rejected_path, headers: { "Accept-Language" => "en" }
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "remettre en attente : la visite revient dans la file, journalisé" do
    sign_in_as users(:diane)
    assert_difference -> { ModerationAction.where(action: "restore").count } do
      patch restore_admin_visit_path(@visit), params: { version: @visit.review_version }
    end
    assert_redirected_to admin_rejected_path
    assert_equal "Visite remise en attente.", flash[:notice]
    assert_equal :pending, @visit.reload.status
    assert_equal [ "restore", @visit, users(:diane) ], ModerationAction.last.then { |line| [ line.action, line.subject, line.admin ] }
    get admin_visits_path
    assert_select "article#moderation_visit_#{@visit.id}"

    # Plus refusée : rien à faire.
    patch restore_admin_visit_path(@visit), params: { version: @visit.reload.review_version }
    assert_equal "Cette visite n'est plus refusée.", flash[:alert]
  end

  test "remettre en attente un restaurant : il revient dans la file, ses visites restent refusées" do
    visit = counted_visit(users(:alice), @restaurant, moderated: false, rejected_at: Time.current)
    sign_in_as users(:diane)
    patch restore_admin_restaurant_path(@restaurant), params: { version: @restaurant.review_version }
    assert_redirected_to admin_rejected_path
    assert_equal "Restaurant remis en attente.", flash[:notice]
    assert_equal [ :pending, :rejected ], [ @restaurant.reload.status, visit.reload.status ]
    assert_equal "restore", ModerationAction.last.action

    # Son restaurant revenu, la visite peut revenir aussi.
    patch restore_admin_visit_path(visit), params: { version: visit.review_version }
    assert_equal :pending, visit.reload.status
  end

  test "la visite d'un restaurant refusé ne revient pas avant d'être déplacée ; déplacée, elle revient" do
    visit = counted_visit(users(:alice), @restaurant, moderated: false, rejected_at: Time.current)
    sign_in_as users(:diane)
    patch restore_admin_visit_path(visit), params: { version: visit.review_version }
    assert_equal "Son restaurant est refusé : déplace la visite, ou remets d'abord le restaurant en attente.", flash[:alert]
    assert_equal :rejected, visit.reload.status

    patch move_admin_visit_path(visit), params: { restaurant_id: restaurants(:petit_cafe).id, version: visit.review_version, from: "rejected" }
    assert_equal [ restaurants(:petit_cafe), :rejected ], [ visit.reload.restaurant, visit.status ]
    patch restore_admin_visit_path(visit), params: { version: visit.review_version }
    assert_equal :pending, visit.reload.status
  end

  test "remettre en attente une visite changée depuis l'affichage : rien ne change" do
    sign_in_as users(:diane)
    seen = @visit.review_version
    @visit.update!(comment: "Changé")
    patch restore_admin_visit_path(@visit), params: { version: seen }
    assert_match(/a changé/, flash[:alert])
    assert_equal :rejected, @visit.reload.status
  end

  test "une visite sans compte remise en attente n'est plus supprimée par la purge" do
    guest = guest_visit("love", restaurants(:nouveau), moderated: false, rejected_at: 40.days.ago)
    sign_in_as users(:diane)
    patch restore_admin_visit_path(guest), params: { version: guest.review_version }
    PurgeRejectedGuestVisitsJob.perform_now
    assert_equal :pending, guest.reload.status
  end

  test "dans la file, une visite d'un restaurant existant montre son adresse et sa ville" do
    visit = counted_visit(users(:alice), restaurants(:petit_cafe), moderated: false)
    sign_in_as users(:diane)
    get admin_visits_path
    assert_select "article#moderation_visit_#{visit.id} .restaurant-address", "Lyon · 1 place du Marché, 69001 Lyon"
    # Celle qui propose son restaurant le montre en entier, dans sa section.
    proposed = counted_visit(users(:alice), Restaurant.create!(name: "Nouveau", address: "2 rue, 44000 Nantes", latitude: 47.2, longitude: -1.55, user: users(:alice)), moderated: false)
    get admin_visits_path
    assert_select "article#moderation_visit_#{proposed.id} .restaurant-address", count: 0
  end
end
