# Compteurs des réactions de plusieurs visites et restaurants, et réaction de la personne
# connectée à chacun, en deux requêtes. On ne sait pas qui d'autre a réagi.
class Reaction::Tally
  def initialize(reactables, user)
    reactions = Reaction.where(reactable: Array(reactables).select(&:published?))
    @counts = reactions.group(:reactable_type, :reactable_id, :emoji).count
    @own = user ? reactions.where(user: user).pluck(:reactable_type, :reactable_id, :emoji).to_h { |type, id, emoji| [ [ type, id ], emoji ] } : {}
  end

  def count(reactable, emoji)
    @counts.fetch([ *key(reactable), emoji ], 0)
  end

  def own(reactable)
    @own[key(reactable)]
  end

  def any?(reactable)
    Reaction::ALLOWED_EMOJIS.any? { |emoji| count(reactable, emoji).positive? }
  end

  private

  def key(reactable)
    [ reactable.class.polymorphic_name, reactable.id ]
  end
end
