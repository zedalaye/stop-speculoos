require "test_helper"

class ReactionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @visit = visits(:bistrot_bob)
    @restaurant = restaurants(:bistrot)
  end

  test "réagir demande d'être connecté" do
    assert_no_difference "Reaction.count" do
      [ visit_reaction_path(visits(:petit_cafe_alice)), restaurant_reaction_path(restaurants(:petit_cafe)) ].each do |path|
        put path, params: { emoji: "👍" }
        assert_redirected_to sign_in_path
        delete path, params: { emoji: "👍" }
        assert_redirected_to sign_in_path
      end
    end
  end

  test "ajouter, remplacer puis retirer, sans JavaScript" do
    sign_in_as users(:alice)
    { @visit => visit_reaction_path(@visit), @restaurant => restaurant_reaction_path(@restaurant) }.each do |reactable, path|
      put path, params: { emoji: "👍" }
      assert_redirected_to reactable
      assert_equal [ "👍" ], emojis(reactable)

      put path, params: { emoji: "❤️" }, headers: { "Referer" => restaurant_url(@restaurant) }
      assert_redirected_to restaurant_path(@restaurant)
      assert_equal [ "❤️" ], emojis(reactable)

      delete path, params: { emoji: "❤️" }
      assert_response :see_other
      assert_empty emojis(reactable)
    end
  end

  test "Turbo Stream : seuls les boutons de l'élément sont remplacés, par fusion" do
    sign_in_as users(:alice)
    put visit_reaction_path(@visit), params: { emoji: "😮" }, as: :turbo_stream
    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream", count: 1
    assert_select "turbo-stream[action=replace][method=morph][target=reactions_visit_#{@visit.id}] #reactions_visit_#{@visit.id}"
    assert_select "#reaction_surprise_visit_#{@visit.id}[aria-pressed=true][aria-label='Surprise, 1 réaction']"

    delete visit_reaction_path(@visit), params: { emoji: "😮" }, as: :turbo_stream
    assert_select "#reaction_surprise_visit_#{@visit.id}[aria-pressed=false][aria-label='Surprise, aucune réaction']"
  end

  test "boutons : un formulaire par emoji, état et libellé accessibles, dans les deux langues" do
    Reaction.set(@visit, users(:alice), "❤️")
    Reaction.set(@visit, users(:diane), "❤️")
    sign_in_as users(:alice)
    { "fr" => [ "Réactions", "Cœur, 2 réactions", "Tristesse, aucune réaction" ], "en" => [ "Reactions", "Heart, 2 reactions", "Sadness, no reaction" ] }.each do |locale, (group, heart, sadness)|
      [ visit_path(@visit), restaurant_path(@restaurant) ].each do |path|
        get path, headers: { "Accept-Language" => locale }
        assert_no_match(/translation[ _]missing/i, response.body)
        assert_select "#reactions_visit_#{@visit.id}[role=group][aria-label='#{group}']" do
          assert_select "form button[type=submit]", count: 5
          assert_select "button[aria-pressed=true]", count: 1
          assert_select "form[action='#{visit_reaction_path(@visit)}']:has(input[name=_method][value=delete]) button[aria-pressed=true][aria-label='#{heart}']"
          assert_select "form:has(input[name=_method][value=put]):has(input[name=emoji][value='😢']) button[aria-pressed=false][aria-label='#{sadness}']"
          assert_select "input[value='😡']", count: 0
        end
      end
    end
    assert_select "#reactions_restaurant_#{@restaurant.id} button", count: 5
  end

  test "sans compte, ou pour l'auteur de la visite : compteurs sans bouton" do
    Reaction.set(@visit, users(:alice), "❤️")
    get visit_path(@visit)
    assert_select "#reactions_visit_#{@visit.id}" do
      assert_select "button", count: 0
      assert_select "[role=img]", count: 1
      assert_select "[role=img][aria-label='Cœur, 1 réaction']"
      assert_select "a[href=?]", sign_in_path
    end

    sign_in_as users(:bob)
    [ visit_path(@visit), visits_path ].each do |path|
      get path
      assert_select "#reactions_visit_#{@visit.id} button", count: 0
      assert_select "#reactions_visit_#{@visit.id} [aria-label='Cœur, 1 réaction']"
      assert_select "#reactions_visit_#{@visit.id} a", count: 0
    end

    Reaction.delete_all
    get visit_path(@visit)
    assert_select "#reactions_visit_#{@visit.id}", count: 0
  end

  test "le nombre de requêtes ne dépend ni des visites ni des réactions" do
    sign_in_as users(:alice)
    paths = [ restaurant_path(@restaurant), visits_path ]
    paths.each { |path| get path }
    before = paths.map { |path| queries { get path } }

    [ users(:alice), users(:bob) ].each do |author|
      3.times { |n| Visit.create!(user: author, restaurant: @restaurant, **rated, moderated: true, created_at: (n + 2).days.ago) }
    end
    @restaurant.visits.each { |visit| [ users(:bob), users(:diane) ].each { |user| Reaction.set(visit, user, "👍") } }
    assert_equal before, paths.map { |path| queries { get path } }
  end

  test "qui a réagi n'est affiché nulle part, même à un admin ou à l'auteur" do
    quiet = User.create!(email: "eve@example.com", username: "eve-discrete", password: "assez-long", activated_at: Time.current)
    Reaction.set(@visit, quiet, "❤️")
    Reaction.set(@restaurant, quiet, "❤️")
    [ users(:diane), users(:bob) ].each do |user|
      sign_in_as user
      [ visit_path(@visit), restaurant_path(@restaurant) ].each do |path|
        get path
        assert_select "[aria-label='Cœur, 1 réaction']"
        assert_no_match(/eve-discrete/, response.body)
      end
      delete sign_out_path
    end
  end

  test "un élément qui repasse en modération garde ses réactions, masquées jusqu'à sa validation" do
    Reaction.set(@visit, users(:alice), "❤️")
    add_photo_record(@visit)
    group = "#reactions_visit_#{@visit.id}"

    assert_no_difference "Reaction.count" do
      @visit.revise({ comment: "Nouveau" })
      [ -> { }, -> { @visit.reject! } ].each do |change|
        change.call
        [ users(:bob), users(:diane) ].each do |user|
          sign_in_as user
          [ visit_path(@visit), visits_path, admin_visits_path ].each do |path|
            get path
            assert_select group, count: 0
          end
          delete sign_out_path
        end
      end
      @visit.approve!
    end

    get visit_path(@visit)
    assert_select "#{group} [aria-label='Cœur, 1 réaction']"
  end

  test "un restaurant retiré masque ses réactions et celles de ses visites, sans les perdre" do
    Reaction.set(@restaurant, users(:alice), "👍")
    Reaction.set(@visit, users(:alice), "❤️")
    sign_in_as users(:diane)
    assert_no_difference "Reaction.count" do
      @restaurant.reject!
      [ restaurant_path(@restaurant), visit_path(@visit) ].each do |path|
        get path
        assert_response :success
        assert_select "[id^=reactions_]", count: 0
      end
      @restaurant.approve!
    end
    get restaurant_path(@restaurant)
    assert_select "#reactions_restaurant_#{@restaurant.id} [aria-label='Pouce levé, 1 réaction']"
  end

  test "un double clic donne le même résultat qu'un clic" do
    sign_in_as users(:alice)
    2.times { put visit_reaction_path(@visit), params: { emoji: "👍" } }
    assert_equal [ "👍" ], emojis(@visit)
    2.times { delete visit_reaction_path(@visit), params: { emoji: "👍" } }
    assert_response :see_other
    assert_empty emojis(@visit)
  end

  test "une page ancienne ne retire pas une réaction remplacée depuis" do
    sign_in_as users(:alice)
    put visit_reaction_path(@visit), params: { emoji: "❤️" }
    delete visit_reaction_path(@visit), params: { emoji: "👍" }
    assert_equal [ "❤️" ], emojis(@visit)
  end

  test "seulement les cinq emojis, et seulement sa réaction" do
    sign_in_as users(:alice)
    assert_no_difference "Reaction.count" do
      [ "😡", "🍪", "", "👍👍", "<b>" ].each do |emoji|
        put visit_reaction_path(@visit), params: { emoji: emoji }
        assert_response :unprocessable_entity
      end
      [ nil, [ "👍" ], { a: "👍" } ].each do |emoji|
        put visit_reaction_path(@visit), params: { emoji: emoji }
        assert_response :unprocessable_entity
      end
    end
    Reaction::ALLOWED_EMOJIS.each do |emoji|
      put visit_reaction_path(@visit), params: { emoji: emoji, user_id: users(:bob).id }
      assert_equal [ [ emoji, users(:alice) ] ], @visit.reactions.reload.map { |reaction| [ reaction.emoji, reaction.user ] }
    end
  end

  test "30 réactions par minute et par compte" do
    with_rate_limit_store do
      freeze_time do
        sign_in_as users(:alice)
        30.times { |n| put visit_reaction_path(@visit), params: { emoji: n.even? ? "👍" : "❤️" } }
        assert_response :see_other
        delete visit_reaction_path(@visit), params: { emoji: "❤️" }
        assert_response :too_many_requests
        assert_equal [ "❤️" ], emojis(@visit)
        delete sign_out_path

        sign_in_as users(:diane)
        put visit_reaction_path(@visit), params: { emoji: "👍" }
        assert_response :see_other
      end
    end
  end

  test "pas de réaction à sa propre visite" do
    sign_in_as users(:bob)
    assert_not_reactable visit_reaction_path(@visit)
  end

  test "pas de réaction à un élément en attente, refusé ou inconnu, même pour son auteur ou un admin" do
    pending = visits(:petit_cafe_en_attente)
    restaurant = restaurants(:en_attente)
    2.times do
      [ users(:alice), users(:bob), users(:diane) ].each do |user|
        sign_in_as user
        [ visit_reaction_path(pending), restaurant_reaction_path(restaurant), visit_reaction_path(0), restaurant_reaction_path(0) ].each { |path| assert_not_reactable(path) }
        delete sign_out_path
      end
      [ pending, restaurant ].each(&:reject!)
    end
  end

  test "pas de réaction à une visite validée dont le restaurant n'est plus publié" do
    @restaurant.reject!
    [ users(:alice), users(:diane) ].each do |user|
      sign_in_as user
      assert_not_reactable visit_reaction_path(@visit)
      delete sign_out_path
    end
  end

  private

  def queries(&block)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &block)
    count
  end

  def emojis(reactable)
    reactable.reactions.reload.map(&:emoji)
  end

  def assert_not_reactable(path)
    assert_no_difference "Reaction.count" do
      put path, params: { emoji: "👍" }
      assert_response :not_found
      delete path, params: { emoji: "👍" }
      assert_response :not_found
    end
  end
end
