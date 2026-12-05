# « L'avis des visiteurs » sur la fiche d'un restaurant : pour chaque question de soin, la
# réponse la plus proche de la moyenne. Une personne n'y a qu'un avis, celui de sa dernière
# visite qui rapporte (Visit.latest_reviews) ; ni les visites sans compte, ni l'ancienne
# échelle. Les réponses « Je préfère ne pas me prononcer » ne comptent pas. Une requête.
class RestaurantReview
  Answer = Data.define(:question, :count, :answer)

  def self.for(restaurant)
    columns = Scoring::QUESTIONS.flat_map { |question| [ Visit.arel_table[question].count, Visit.arel_table[question].sum ] }
    row = Visit.unscoped.from(Visit.latest_reviews([ restaurant.id ]), :visits).pick(Arel.sql("COUNT(*)"), *columns)
    new(row.first, row.drop(1).each_slice(2).to_a)
  end

  attr_reader :people

  # people : personnes dont l'avis compte ; totals : [réponses, somme] de chaque question, dans
  # l'ordre de Scoring::QUESTIONS.
  def initialize(people, totals)
    @people = people
    @answers = Scoring::QUESTIONS.zip(totals).filter_map do |question, (count, sum)|
      next if count.to_i.zero?

      Answer.new(question:, count:, answer: Scoring::ANSWERS.fetch(Rational(sum, count).round))
    end
  end

  # Les questions qui ont au moins une réponse.
  def answers
    @answers
  end

  def any?
    @answers.any?
  end
end
