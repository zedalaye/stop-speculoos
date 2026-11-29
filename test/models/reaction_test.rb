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

  test "les réactions disparaissent avec le compte, la visite ou le restaurant" do
    Reaction.set(visits(:bistrot_bob), users(:alice), "👍")
    assert_difference("Reaction.count", -1) { visits(:bistrot_bob).destroy! }
    assert_difference("Reaction.count", -2) { restaurants(:petit_cafe).destroy! }

    Reaction.set(visits(:bistrot_alice), users(:bob), "👍") # visite d'Alice
    Reaction.set(restaurants(:bistrot), users(:alice), "👍") # réaction d'Alice
    Reaction.set(restaurants(:bistrot), users(:diane), "👍")
    assert_difference("Reaction.count", -2) { users(:alice).destroy! }
    assert_equal [ users(:diane) ], Reaction.all.map(&:user)
  end

  test "orphaned : seulement les réactions à un élément disparu, purgées chaque jour" do
    assert_empty Reaction.orphaned
    [ visits(:petit_cafe_alice), restaurants(:nouveau) ].each do |reactable|
      Reaction.set(reactable, users(:diane), "👍")
      reactable.delete
    end
    assert_difference("Reaction.count", -3) { Reaction.orphaned.delete_all }
    assert Reaction.exists?(reactions(:alice_pouce_petit_cafe).id)

    tasks = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production").values
    assert_includes tasks.pluck("command"), "Reaction.orphaned.delete_all"
  end

  test "un compte qui a réagi n'est pas purgé comme jamais activé" do
    carole = users(:carole)
    carole.update_columns(updated_at: 1.year.ago)
    assert_includes User.abandoned, carole
    Reaction.set(restaurants(:bistrot), carole, "👍")
    assert_not_includes User.abandoned, carole
  end

  test "chaque emoji a un libellé dans les deux langues" do
    assert_equal 5, Reaction::ALLOWED_EMOJIS.size
    I18n.available_locales.each do |locale|
      Reaction::EMOJIS.each_value { |name| assert I18n.exists?("reactions.emojis.#{name}", locale), "#{locale} #{name}" }
    end
  end

  test "« en colère » est refusé" do
    reaction = Reaction.new(reactable: visits(:bistrot_bob), user: users(:alice), emoji: "😡")
    assert_not reaction.valid?
    assert reaction.errors.of_kind?(:emoji, :inclusion)
    assert_raises(ArgumentError) { Reaction.set(visits(:bistrot_bob), users(:alice), "😡") }
  end

  test "la migration supprime les réactions « en colère », et elles seules" do
    require Rails.root.join("db/migrate/20261129150000_delete_anger_reactions").to_s
    Reaction.insert!({ reactable_type: "Visit", reactable_id: visits(:bistrot_bob).id, user_id: users(:alice).id, emoji: "😡" })
    kept = Reaction.where.not(emoji: "😡").order(:id).map(&:attributes)

    ActiveRecord::Migration.suppress_messages { DeleteAngerReactions.new.migrate(:up) }

    assert_not Reaction.exists?(emoji: "😡")
    assert_equal kept, Reaction.order(:id).map(&:attributes)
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
