# Le texte cherché dans les restaurants (Restaurant.matching, Restaurant.search et la page
# Restaurants), en une seule requête SQL bornée. Les lettres et les chiffres seuls sont cherchés :
# ni % ni _ n'arrivent dans LIKE, et chaque mot est cité avant d'entrer dans le SQL.
#
# Quatre niveaux, du plus sûr au plus tolérant ; un restaurant est trouvé s'il atteint l'un
# d'eux, et classé selon le meilleur :
#   0. chaque mot est présent tel quel dans le nom ou l'adresse (donc la ville), sans accents
#      ni casse : le comportement d'origine ;
#   1. le nom compacté (Restaurant#compact_name : sans accents, casse, espaces, tirets ni
#      apostrophes, lettres doublées ramenées à une) est égal au texte compacté ;
#   2. le nom compacté contient le texte compacté (« mama mia », « latelier ») ;
#   3. le nom compacté ressemble au texte compacté par trigrammes (pg_trgm), au-dessus de
#      SIMILARITY, du plus proche au moins proche (« pizaria » trouve « Pizzeria »).
# À rang égal : par nom. Sans pg_trgm dans la base, le niveau 3 est ignoré.
class RestaurantQuery
  MAX_WORDS = 6
  MAX_LENGTH = 100

  # Textes compactés de moins de lettres : seuls les mots du niveau 0 comptent. Les trigrammes
  # de textes trop courts (3 lettres : 1 à 4 trigrammes) ressemblent à presque tout.
  MIN_COMPACT_LENGTH = 3
  MIN_TRIGRAM_LENGTH = 4

  # Part de trigrammes communs avec le nom compacté, de 0 à 1, pour être « proche ». Mesuré sur
  # des exemples : de vraies fautes restent à 0,40 ou plus (« mama mya » → Mamma Mia 0,40,
  # « mamma mija » 0,50, « comptoire » → Le Comptoir 0,40, « chez pol » → Chez Paul 0,42,
  # « pizaria » → Pizzeria 0,45, « bouchon lionais » → Le Bouchon Lyonnais 0,45) tandis que des
  # noms sans rapport restent à 0,33 ou moins (« mama mya » → Mamma Rosa 0,33, « pizaria » →
  # Pizza Hut 0,33, « le cèdre » → Le Cercle 0,31). 0,35 tient entre les deux. Au-dessus du seuil
  # par défaut de l'extension (0,3), qui sert de préfiltre à l'index. Les lettres doublées
  # (« pizeria » pour Pizzeria) sont déjà réglées au niveau 2. Le nom entier compte : une faute
  # dans un nom long (« Pizzeria Napoli ») dilue la ressemblance et n'est pas toujours rattrapée.
  SIMILARITY = 0.35

  # Lettres accentuées de l'alphabet latin, en majuscules aussi : lower() ne les change pas
  # avec une base en locale C. Apostrophes et tirets séparent les mots. Même liste que la
  # migration qui remplit compact_name.
  ACCENTED = "àáâãäåāçćčèéêëēėęìíîïīñńòóôõöøōśšùúûüūýÿžźżÀÁÂÃÄÅĀÇĆČÈÉÊËĒĖĘÌÍÎÏĪÑŃÒÓÔÕÖØŌŚŠÙÚÛÜŪÝŸŽŹŻ'’-".freeze
  UNACCENTED = "aaaaaaaccceeeeeeeiiiiinnooooooossuuuuuyyzzzaaaaaaaccceeeeeeeiiiiinnooooooossuuuuuyyzzz   ".freeze

  attr_reader :words

  # Les mots d'un texte (les 100 premiers caractères, 6 mots de 2 lettres ou chiffres au moins),
  # ou nil s'il n'y a rien à chercher.
  def self.parse(text)
    words = text.to_s.first(MAX_LENGTH).split(/[^\p{L}\p{N}]+/).select { |word| word.length >= 2 }.first(MAX_WORDS)
    new(words) if words.any?
  end

  def initialize(words)
    @words = words
  end

  # Le niveau 3 demande pg_trgm dans la base (Restaurant.trigram?, lu une fois).
  def trigram?
    Restaurant.trigram?
  end

  # La condition : l'un des niveaux.
  def condition
    [ all_words, contained, (similar if trigram?) ].compact.map { |sql| "(#{sql})" }.join(" OR ")
  end

  # Le rang, du meilleur (0) au moins bon.
  def rank
    <<~SQL.squish
      CASE WHEN #{all_words} THEN 0
           WHEN #{usable} AND restaurants.compact_name = #{compact_text} THEN 1
           WHEN #{contained} THEN 2
           ELSE 3 END
    SQL
  end

  # À rang égal, les plus proches par trigrammes d'abord (rang 3 seulement).
  def closeness
    trigram? ? "CASE WHEN #{similar} AND NOT (#{contained}) AND NOT (#{all_words}) THEN similarity(restaurants.compact_name, #{compact_text}) ELSE 0 END DESC" : nil
  end

  # La même transformation que la colonne compact_name, sur un texte SQL.
  def self.compact_sql(text)
    "regexp_replace(regexp_replace(#{fold_sql(text)}, '[^[:alnum:]]', '', 'g'), '([a-z])\\1+', '\\1', 'g')"
  end

  # Sans accents ni casse.
  def self.fold_sql(text)
    ligatures = { "œ" => "oe", "Œ" => "oe", "æ" => "ae", "Æ" => "ae" }.reduce(text) do |sql, (from, to)|
      "replace(#{sql}, #{quote(from)}, #{quote(to)})"
    end
    "lower(translate(#{ligatures}, #{quote(ACCENTED)}, #{quote(UNACCENTED)}))"
  end

  def self.quote(text)
    Restaurant.connection.quote(text)
  end

  private

  def all_words
    haystack = self.class.fold_sql("restaurants.name || ' ' || restaurants.address")
    words.map { |word| "#{haystack} LIKE concat('%', #{self.class.fold_sql(self.class.quote(word))}, '%')" }.join(" AND ")
  end

  # Le texte compacté (un texte SQL, constant : PostgreSQL ne le calcule qu'une fois).
  def compact_text
    self.class.compact_sql(self.class.quote(words.join(" ")))
  end

  def usable
    "length(#{compact_text}) >= #{MIN_COMPACT_LENGTH}"
  end

  def contained
    "#{usable} AND restaurants.compact_name LIKE concat('%', #{compact_text}, '%')"
  end

  # % utilise l'index et le seuil par défaut de l'extension (0,3) ; la similarité applique le nôtre.
  def similar
    "length(#{compact_text}) >= #{MIN_TRIGRAM_LENGTH} AND restaurants.compact_name % #{compact_text} AND similarity(restaurants.compact_name, #{compact_text}) >= #{SIMILARITY}"
  end
end
