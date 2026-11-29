require "test_helper"

class ReactionTest < ActiveSupport::TestCase
  test "une réaction avec un emoji autorisé est valide, sur une visite ou un restaurant" do
    assert Reaction.new(user: users(:alice), reactable: visits(:bistrot_bob), emoji: "😄").valid?
    assert Reaction.new(user: users(:bob), reactable: restaurants(:brasserie), emoji: "😮").valid?
  end

  test "l'emoji doit faire partie de la liste autorisée" do
    assert_not Reaction.new(user: users(:alice), reactable: visits(:bistrot_bob), emoji: "🍪").valid?
    assert_not Reaction.new(user: users(:alice), reactable: visits(:bistrot_bob), emoji: "").valid?
  end

  test "une seule réaction par utilisateur et par élément" do
    duplicate = Reaction.new(user: users(:bob), reactable: visits(:petit_cafe_alice), emoji: "👍")
    assert_not duplicate.valid?
    assert duplicate.errors.of_kind?(:user_id, :taken)
  end

  test "la même personne peut réagir à deux éléments différents" do
    assert Reaction.new(user: users(:bob), reactable: visits(:bistrot_alice), emoji: "👍").valid?
  end

  test "l'index unique protège aussi la base" do
    duplicate = Reaction.new(user: users(:bob), reactable: visits(:petit_cafe_alice), emoji: "👍")
    assert_raises(ActiveRecord::RecordNotUnique) { duplicate.save!(validate: false) }
  end

  test "set ajoute puis remplace, sans doublon, en gardant la date d'ajout" do
    visit = visits(:bistrot_bob)
    assert_difference("Reaction.count") { Reaction.set(visit, users(:alice), "👍") }
    reaction = visit.reactions.sole
    assert_no_difference("Reaction.count") do
      Reaction.set(visit, users(:alice), "👍")
      Reaction.set(visit, users(:alice), "❤️")
    end
    assert_equal "❤️", reaction.reload.emoji
    assert_equal [ users(:alice), visit ], [ reaction.user, reaction.reactable ]
    assert_operator reaction.created_at, :<=, reaction.updated_at
  end

  test "set ne touche ni aux autres personnes, ni aux autres éléments" do
    assert_difference("Reaction.count", 2) do
      Reaction.set(restaurants(:petit_cafe), users(:bob), "😄")
      Reaction.set(visits(:bistrot_alice), users(:bob), "😄")
    end
    assert_equal "👍", reactions(:alice_pouce_petit_cafe).reload.emoji
    assert_equal "❤️", reactions(:bob_aime_visite_alice).reload.emoji
  end

  test "set refuse un autre emoji" do
    [ "🍪", "", nil, "❤" ].each { |emoji| assert_raises(ArgumentError) { Reaction.set(visits(:bistrot_bob), users(:alice), emoji) } }
  end

  test "unset ne retire que l'emoji vu, de cette personne, sur cet élément" do
    visit = visits(:petit_cafe_alice)
    Reaction.set(visit, users(:diane), "❤️")
    assert_no_difference("Reaction.count") { Reaction.unset(visit, users(:bob), "👍") }
    assert_difference("Reaction.count", -1) { Reaction.unset(visit, users(:bob), "❤️") }
    assert_equal [ users(:diane) ], visit.reactions.map(&:user)
  end

  test "on réagit à ce qui est publié, sauf à sa propre visite" do
    visit, restaurant = visits(:petit_cafe_alice), restaurants(:en_attente)
    assert visit.accepts_reaction_from?(users(:bob))
    assert_not visit.accepts_reaction_from?(users(:alice))
    assert_not visit.accepts_reaction_from?(nil)

    assert_not restaurant.accepts_reaction_from?(users(:diane))
    restaurant.approve!
    assert restaurant.accepts_reaction_from?(restaurant.user), "un restaurant n'est pas à la personne qui l'a ajouté"

    visit.restaurant.reject!
    assert_not visit.reload.accepts_reaction_from?(users(:bob))
  end
end
