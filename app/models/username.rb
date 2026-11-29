# Forme des pseudos : normalisation, caractères acceptés, et « squelette » commun à
# deux pseudos qu'on confondrait à l'écran.
module Username
  # Lettres latines sans décomposition Unicode.
  LETTERS = { "æ" => "ae", "œ" => "oe", "ø" => "o", "ł" => "l", "đ" => "d", "ß" => "ss" }.freeze
  # Chiffres qui passent pour des lettres.
  LOOKALIKES = { "0" => "o", "1" => "l" }.freeze
  SEPARATORS = "- _.'".freeze

  class << self
    # NFKC réunit les variantes d'un même caractère (pleine chasse, ligatures, accent
    # décomposé) ; l'apostrophe typographique devient droite.
    def normalize(username)
      username.unicode_normalize(:nfkc).tr("’", "'").downcase.strip.gsub(/ +/, " ")
    end

    # Lettres latines, accents compris, chiffres 0 à 9, et un séparateur entre deux.
    # Sont donc refusés les autres alphabets et les caractères invisibles.
    def acceptable?(username)
      return false if username.match?(/\p{M}/)

      fold(username).match?(/\A[a-z0-9]+(?:[#{Regexp.escape(SEPARATORS)}][a-z0-9]+)*\z/o)
    end

    # « Léa.0 » et « lea_o » ont le même squelette.
    def skeleton(username)
      fold(normalize(username)).delete(SEPARATORS).gsub(/[01]/, LOOKALIKES)
    end

    private

    # Sans accents : à = a, ç = c, œ = oe…
    def fold(username)
      username.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").gsub(/[#{LETTERS.keys.join}]/o, LETTERS)
    end
  end
end
