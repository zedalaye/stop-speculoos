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
    assert_includes duplicate.errors[:user_id], "can only react once per item"
  end

  test "la même personne peut réagir à deux éléments différents" do
    assert Reaction.new(user: users(:bob), reactable: visits(:bistrot_alice), emoji: "👍").valid?
  end

  test "l'index unique protège aussi la base" do
    duplicate = Reaction.new(user: users(:bob), reactable: visits(:petit_cafe_alice), emoji: "👍")
    assert_raises(ActiveRecord::RecordNotUnique) { duplicate.save!(validate: false) }
  end
end
