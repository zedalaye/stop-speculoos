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

  test "seulement les six emojis, et seulement sa réaction" do
    sign_in_as users(:alice)
    assert_no_difference "Reaction.count" do
      [ "🍪", "", "👍👍", "<b>" ].each do |emoji|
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
