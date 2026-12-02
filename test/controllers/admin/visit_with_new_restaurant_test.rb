require "test_helper"

# Une visite et le restaurant nouveau proposé avec elle se relisent ensemble : valider la
# visite valide le restaurant (même transaction, journalisé) ; refuser l'un sans l'autre reste
# possible. Une visite d'un restaurant refusé ne se publie pas.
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
    other_admin_decision = -> { @restaurant.reject! }
    other_admin_decision.call
    patch approve_admin_visit_path(@visit), params: { version: @visit.review_version, restaurant_version: seen }
    assert_match(/a changé/, flash[:alert])

    @restaurant.update!(rejected_at: nil)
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

  test "restaurant refusé : la visite validée ensuite ne se publie pas" do
    patch reject_admin_restaurant_path(@restaurant), params: { version: @restaurant.review_version, from: "visits" }
    assert_redirected_to admin_visits_path
    get admin_visits_path
    assert_select "article#moderation_visit_#{@visit.id} .rejected-restaurant", "Restaurant refusé : cette visite ne sera pas publiée."

    patch approve_admin_visit_path(@visit), params: { version: @visit.review_version }
    assert_equal "Visite approuvée.", flash[:notice]
    assert_equal [ :approved, :rejected ], [ @visit.reload.status, @restaurant.reload.status ]
    assert_not @visit.published?
    assert_not_includes Visit.published, @visit
    assert_not_includes Visit.visible_to(users(:bob)), @visit

    delete sign_out_path
    get visit_path(@visit)
    assert_response :not_found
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
