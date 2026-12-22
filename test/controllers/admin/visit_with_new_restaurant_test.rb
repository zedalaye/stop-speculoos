require "test_helper"

# Une visite et le restaurant nouveau proposé avec elle se relisent ensemble : valider la
# visite valide le restaurant (même transaction, journalisé) ; refuser la visite seule reste
# possible. Refuser un restaurant refuse ses visites en attente ; la visite d'un restaurant
# refusé ne s'approuve pas.
class Admin::VisitWithNewRestaurantTest < ActionDispatch::IntegrationTest
  setup do
    @restaurant = restaurants(:en_attente) # proposé par Alice
    @restaurant.update!(address: "5 Rue des Arts, 31000 Toulouse, France")
    @visit = counted_visit(users(:alice), @restaurant, moderated: false)
    sign_in_as users(:diane)
  end

  test "la file montre le restaurant nouveau avec la visite, et des boutons pour chacun" do
    twin = Restaurant.create!(name: "Le pas encore", address: "Ici", latitude: @restaurant.latitude, longitude: @restaurant.longitude, moderated: true)
    get admin_visits_path
    article = "article#moderation_visit_#{@visit.id}"
    section = "#{article} section#new_restaurant_#{@restaurant.id}"
    assert_select section, text: /Nouveau restaurant, proposé avec cette visite/
    assert_select "#{section} p", text: "5 Rue des Arts, 31000 Toulouse, France"
    assert_select "#{section} .restaurant-region", "Région : Occitanie"
    assert_select "#{section} [id^=possible_duplicates] a[href=?]", restaurant_path(twin)
    assert_select "#{section} form[action=?]", approve_admin_restaurant_path(@restaurant) do
      assert_select "input[name=from][value=visits]"
      assert_select "button", "Approuver le restaurant seul"
    end
    assert_select "#{section} form[action=?] input[name=from][value=visits]", reject_admin_restaurant_path(@restaurant)
    assert_select "#{article} > div form[action=?]", approve_admin_visit_path(@visit) do
      assert_select "button", "Approuver la visite et le restaurant"
      assert_select "input[name=restaurant_version][value=?]", @restaurant.review_version
    end
    assert_select "#{article} > div form[action=?] input[name=restaurant_version]", reject_admin_visit_path(@visit), count: 0
  end

  test "la région n'est montrée qu'aux admins" do
    delete sign_out_path
    sign_in_as users(:alice)
    [ restaurant_path(@restaurant), visit_path(@visit), new_visit_path(q: "toulouse") ].each do |path|
      get path
      assert_select ".restaurant-region", count: 0
      assert_no_match(/Occitanie/, response.body)
    end
  end

  test "valider la visite valide son restaurant nouveau, journalisé, et publie les deux" do
    assert_difference -> { ModerationAction.count }, 2 do
      patch approve_admin_visit_path(@visit), params: { version: @visit.review_version, restaurant_version: @restaurant.review_version }
    end
    assert_redirected_to admin_visits_path
    assert_equal "Visite et restaurant approuvés.", flash[:notice]
    assert [ @visit.reload, @restaurant.reload ].all?(&:published?)
    assert_equal [ [ "approve", @restaurant ], [ "approve", @visit ] ], ModerationAction.order(:id).last(2).map { |line| [ line.action, line.subject ] }
    assert_equal "occitanie", @restaurant.region

    delete sign_out_path
    get restaurant_path(@restaurant)
    assert_select "#visit_#{@visit.id}"
  end

  test "restaurant changé depuis l'affichage, ou version absente : rien n'est décidé" do
    seen = @restaurant.review_version
    other_admin_decision = -> { @restaurant.approve! }
    other_admin_decision.call
    patch approve_admin_visit_path(@visit), params: { version: @visit.review_version, restaurant_version: seen }
    assert_match(/a changé/, flash[:alert])

    @restaurant.update!(moderated: false)
    patch approve_admin_visit_path(@visit), params: { version: @visit.review_version }
    assert_match(/a changé/, flash[:alert])

    assert_equal [ :pending, :pending ], [ @visit.reload.status, @restaurant.reload.status ]
    assert_equal 0, ModerationAction.count
  end

  test "sans journal, ni la visite ni le restaurant" do
    with_failing_journal do
      patch approve_admin_visit_path(@visit), params: { version: @visit.review_version, restaurant_version: @restaurant.review_version }
    end
    assert_equal [ :pending, :pending ], [ @visit.reload.status, @restaurant.reload.status ]
  end

  test "refuser la visite laisse le restaurant en attente" do
    patch reject_admin_visit_path(@visit), params: { version: @visit.review_version }
    assert_equal [ :rejected, :pending ], [ @visit.reload.status, @restaurant.reload.status ]
  end

  test "valider le restaurant seul depuis la file des visites y ramène, la visite reste à relire" do
    patch approve_admin_restaurant_path(@restaurant), params: { version: @restaurant.review_version, from: "visits" }
    assert_redirected_to admin_visits_path
    assert_equal [ :pending, :approved ], [ @visit.reload.status, @restaurant.reload.status ]

    patch approve_admin_restaurant_path(restaurants(:nouveau)), params: { version: "x", from: "https://ailleurs.test" }
    assert_redirected_to admin_restaurants_path

    get admin_visits_path
    assert_select "section#new_restaurant_#{@restaurant.id}", count: 0
    assert_select "article#moderation_visit_#{@visit.id} form[action=?] button", approve_admin_visit_path(@visit), "Approuver"
  end

  test "refuser le restaurant refuse les visites en attente de son auteur, chaque décision journalisée" do
    other = counted_visit(users(:alice), @restaurant, moderated: false, created_at: 3.days.ago)
    approved = counted_visit(users(:diane), @restaurant)
    already_rejected = counted_visit(users(:bob), @restaurant, moderated: false, rejected_at: 1.day.ago, created_at: 2.days.ago)
    elsewhere = counted_visit(users(:bob), restaurants(:nouveau), moderated: false)

    get admin_visits_path
    article = "article#moderation_visit_#{@visit.id}"
    assert_select "#{article} #pending_visits_restaurant_#{@restaurant.id} li", 2
    assert_select "#{article} #new_restaurant_#{@restaurant.id} form[action=?][data-turbo-confirm=?] input[name=pending_visits][value=?]",
      reject_admin_restaurant_path(@restaurant), "Refuser aussi 2 visites en attente (alice) ?", [ @visit.id, other.id ].sort.join(",")
    assert_difference -> { ModerationAction.count }, 3 do
      patch reject_admin_restaurant_path(@restaurant), params: { version: @restaurant.review_version, from: "visits", pending_visits: [ @visit.id, other.id ].sort.join(",") }
    end
    assert_redirected_to admin_visits_path
    assert_equal "Restaurant refusé, avec ses visites en attente.", flash[:notice]
    assert_equal [ :rejected, :rejected, :rejected ], [ @restaurant, @visit, other ].map { |record| record.reload.status }
    assert_equal [ :approved, :pending ], [ approved, elsewhere ].map { |record| record.reload.status }
    assert_equal already_rejected.updated_at, already_rejected.reload.updated_at
    assert_equal [ [ "reject", @visit ], [ "reject", other ], [ "reject", @restaurant ] ],
      ModerationAction.order(:id).last(3).map { |line| [ line.action, line.subject ] }
    assert ModerationAction.last(3).all? { |line| line.admin == users(:diane) }

    get admin_visits_path
    assert_select "article#moderation_visit_#{@visit.id}", count: 0
    assert_select "article#moderation_visit_#{elsewhere.id}"
  end

  test "refuser le restaurant laisse en attente les visites des autres comptes, à déplacer" do
    bob = counted_visit(users(:bob), @restaurant, moderated: false)
    diane = counted_visit(users(:diane), @restaurant, moderated: false)
    get admin_visits_path
    list = "#pending_visits_restaurant_#{@restaurant.id}"
    assert_select "#{list} li", /alice.*refusée si tu refuses le restaurant/m
    assert_select "#{list} li", /bob.*reste en attente si tu refuses le restaurant/m
    assert_select "#new_restaurant_#{@restaurant.id} form[action=?][data-turbo-confirm=?]", reject_admin_restaurant_path(@restaurant),
      "Refuser aussi la visite en attente de alice ? 2 visites en attente d'autres personnes (bob et diane) le resteront, à déplacer."

    assert_difference -> { ModerationAction.count }, 2 do
      patch reject_admin_restaurant_path(@restaurant), params: { version: @restaurant.review_version, from: "visits", pending_visits: [ @visit, bob, diane ].map(&:id).sort.join(",") }
    end
    assert_match(/restent en attente/, flash[:notice])
    assert_equal [ :rejected, :rejected, :pending, :pending ], [ @restaurant, @visit, bob, diane ].map { |record| record.reload.status }

    # Dans la file des visites : une par une, ou toutes ensemble.
    get admin_visits_path
    article = "article#moderation_visit_#{bob.id}"
    assert_select "#{article} .rejected-restaurant", /Déplace-la vers le bon restaurant/
    assert_select "#{article} a.move-link[href=?]", move_admin_visit_path(bob)
    assert_select "#{article} a.merge-link[href=?]", merge_admin_restaurant_path(@restaurant, from: "visits"), "Déplacer toutes les visites de ce restaurant…"

    good = restaurants(:nouveau)
    patch merge_admin_restaurant_path(@restaurant), params: { restaurant_id: good.id, version: @restaurant.review_version, from: "visits" }
    assert_redirected_to admin_visits_path
    assert_equal [ [ good, :pending ] ] * 2, [ bob, diane ].map { |visit| visit.reload; [ visit.restaurant, visit.status ] }
  end

  test "restaurant sans auteur connu : aucune visite n'est refusée avec lui" do
    guest = guest_visit("love", @restaurant.tap { |restaurant| restaurant.update!(moderated: true) }, moderated: false)
    @restaurant.update!(moderated: false, user: nil)
    patch reject_admin_restaurant_path(@restaurant), params: { version: @restaurant.review_version, pending_visits: [ @visit, guest ].map(&:id).sort.join(",") }
    assert_equal [ :rejected, :pending, :pending ], [ @restaurant, @visit, guest ].map { |record| record.reload.status }
  end

  test "depuis la file des restaurants aussi ; sans visite en attente, le message habituel" do
    get admin_restaurants_path
    assert_select "#pending_visits_restaurant_#{@restaurant.id}", /1 visite en attente dans ce restaurant/
    assert_select "#restaurant_#{@restaurant.id} form[action=?][data-turbo-confirm=?]", reject_admin_restaurant_path(@restaurant), "Refuser aussi la visite en attente de alice ?"
    patch reject_admin_restaurant_path(@restaurant), params: { version: @restaurant.review_version, pending_visits: @visit.id.to_s }
    assert_redirected_to admin_restaurants_path
    assert_equal "Restaurant refusé, avec ses visites en attente.", flash[:notice]
    assert_equal :rejected, @visit.reload.status

    restaurant = restaurants(:nouveau)
    restaurant.update!(moderated: false)
    get admin_restaurants_path
    assert_select "#pending_visits_restaurant_#{restaurant.id}", count: 0
    assert_select "#restaurant_#{restaurant.id} form[action=?][data-turbo-confirm]", reject_admin_restaurant_path(restaurant), count: 0
    patch reject_admin_restaurant_path(restaurant), params: { version: restaurant.review_version, pending_visits: "" }
    assert_equal "Restaurant refusé.", flash[:notice]
  end

  test "une visite en attente arrivée depuis l'affichage, ou pas encore vue : le refus n'a pas lieu" do
    other = counted_visit(users(:bob), @restaurant, moderated: false)
    [ @visit.id.to_s, "", nil, [ @visit.id, other.id ].join(",") + ",0" ].each do |shown|
      patch reject_admin_restaurant_path(@restaurant), params: { version: @restaurant.review_version, pending_visits: shown }.compact
      assert_redirected_to admin_restaurants_path
      assert_equal "Les visites en attente de ce restaurant ont changé depuis l'affichage de la page : relis-les avant de refuser.", flash[:alert]
    end
    assert_equal [ :pending, :pending, :pending ], [ @restaurant, @visit, other ].map { |record| record.reload.status }
    assert_equal 0, ModerationAction.count
  end

  test "sans journal, ni le restaurant ni ses visites ne sont refusés" do
    with_failing_journal do
      patch reject_admin_restaurant_path(@restaurant), params: { version: @restaurant.review_version, from: "visits", pending_visits: @visit.id.to_s }
    end
    assert_equal [ :pending, :pending ], [ @visit.reload.status, @restaurant.reload.status ]
    assert_equal 0, ModerationAction.count
  end

  test "la visite d'un restaurant refusé ne s'approuve pas : ni bouton, ni décision" do
    @restaurant.reject!
    @visit.update!(rejected_at: nil) # renvoyée en modération après le refus du restaurant
    get admin_visits_path
    article = "article#moderation_visit_#{@visit.id}"
    assert_select "#{article} .rejected-restaurant", "Restaurant refusé : cette visite ne peut pas être approuvée. Déplace-la vers le bon restaurant."
    assert_select "#{article} form[action=?]", approve_admin_visit_path(@visit), count: 0
    assert_select "#{article} form[action=?] button", reject_admin_visit_path(@visit), "Refuser"

    [ {}, { restaurant_version: @restaurant.review_version } ].each do |extra|
      patch approve_admin_visit_path(@visit), params: { version: @visit.review_version, **extra }
      assert_redirected_to admin_visits_path
      assert_equal "Restaurant refusé : cette visite ne peut pas être approuvée. Déplace-la vers le bon restaurant.", flash[:alert]
    end
    assert_equal [ :pending, :rejected ], [ @visit.reload.status, @restaurant.reload.status ]
    assert_not_includes Visit.published, @visit
    assert_equal 0, ModerationAction.count

    patch reject_admin_visit_path(@visit), params: { version: @visit.review_version }
    assert_equal :rejected, @visit.reload.status
  end

  test "l'identifiant de lieu Google est montré aux admins, avec un lien vers Google Maps" do
    @restaurant.update!(google_place_id: "ChIJ_Lieu-de-test_0123")
    [ admin_visits_path, admin_restaurants_path ].each do |path|
      get path
      assert_select ".restaurant-place", /Identifiant de lieu Google\u00a0: ChIJ_Lieu-de-test_0123/, path
      assert_select ".restaurant-place a[href=?][target=_blank][rel='noopener noreferrer']",
        "https://www.google.com/maps/place/?q=place_id:ChIJ_Lieu-de-test_0123", "voir sur Google Maps"
    end

    @restaurant.update!(google_place_id: nil)
    get admin_visits_path
    assert_select ".restaurant-place", count: 0
  end

  test "la visite d'un autre compte dans ce restaurant en attente ne le valide pas" do
    other = counted_visit(users(:bob), @restaurant, moderated: false)
    patch approve_admin_visit_path(other), params: { version: other.review_version, restaurant_version: @restaurant.review_version }
    assert_match(/a changé/, flash[:alert])
    patch approve_admin_visit_path(other), params: { version: other.review_version }
    assert_equal "Visite approuvée.", flash[:notice]
    assert_equal [ :approved, :pending ], [ other.reload.status, @restaurant.reload.status ]
  end

  test "la file des visites ne fait pas une requête par restaurant nouveau" do
    get admin_visits_path
    few = count_queries { get admin_visits_path }
    3.times do |n|
      restaurant = Restaurant.create!(name: "Nouveau #{n}", address: "#{n} rue, 44000 Nantes", latitude: n, longitude: 1, user: users(:bob))
      counted_visit(users(:bob), restaurant, moderated: false)
    end
    assert_equal few, count_queries { get admin_visits_path }
    assert_select "section[id^=new_restaurant_]", 4
  end

  private

  def count_queries(&block)
    count = 0
    record = ->(*, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record", &block)
    count
  end
end
