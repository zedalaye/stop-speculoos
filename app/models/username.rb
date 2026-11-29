# Forme des pseudos : normalisation, caractères acceptés, et « squelette » commun à
# deux pseudos qu'on confondrait à l'écran.
module Username
  # Lettres latines sans décomposition Unicode.
  LETTERS = { "æ" => "ae", "œ" => "oe", "ø" => "o", "ł" => "l", "đ" => "d", "ß" => "ss" }.freeze
  # Ce qui passe pour autre chose : 0 = o, 1 = i = l, m = rn, w = vv. Toujours remplacé par la
  # forme longue, pour qu'un même mot n'ait qu'un squelette.
  LOOKALIKES = { "0" => "o", "1" => "l", "i" => "l", "m" => "rn", "w" => "vv" }.freeze
  # Le point donnerait à un pseudo l'allure d'un domaine ; d'anciens pseudos en ont un.
  SEPARATORS = "- _'".freeze
  IGNORED = "#{SEPARATORS}.".freeze
  # Noms qui feraient passer pour l'équipe ou pour le site, et tout ce qui leur ressemble. S'y
  # ajoutent le nom du site et ceux des équipes.
  RESERVED = [
    "admin", "admins", "administrateur", "administratrice", "administrateurs", "administration", "administrator", "superadmin",
    "modo", "modos", "modérateur", "modératrice", "modérateurs", "modération", "la modération", "moderator", "moderators",
    "équipe", "l'équipe", "équipe modération", "équipe k-fe", "équipe stop", "équipe love", "team", "the team", "staff",
    "support", "aide", "help", "contact", "assistance", "service client", "sécurité", "security", "officiel", "official",
    "root", "system", "système", "webmaster", "postmaster", "hostmaster", "abuse", "noreply", "robot", "bot",
    "k-fe", "k-fe.fr", "ptit café", "le ptit café",
    "anonyme", "anonymous", "utilisateur", "user", "membre", "compte", "compte supprimé", "compte suspendu"
  ].freeze

  class << self
    # NFKC réunit les variantes d'un même caractère (pleine chasse, ligatures, accent
    # décomposé) ; l'apostrophe typographique devient droite.
    def normalize(username)
      username.unicode_normalize(:nfkc).tr("’", "'").downcase.strip.gsub(/ +/, " ")
    end

    # Lettres latines, accents compris, chiffres 0 à 9, et un séparateur entre deux.
    # Sont donc refusés les autres alphabets, les caractères invisibles et le point.
    def acceptable?(username)
      return false if username.match?(/\p{M}/)

      fold(username).match?(/\A[a-z0-9]+(?:[#{Regexp.escape(SEPARATORS)}][a-z0-9]+)*\z/o)
    end

    # « Léa 0 » et « lea_o », ou « Marine » et « rnarlne », ont le même squelette. Le changer
    # demande de recalculer celui des comptes (migration).
    def skeleton(username)
      fold(normalize(username)).delete(IGNORED).gsub(/[#{LOOKALIKES.keys.join}]/o, LOOKALIKES)
    end

    def reserved?(username)
      reserved_skeletons.include?(skeleton(username))
    end

    private

    def reserved_skeletons
      @reserved_skeletons ||= (RESERVED + displayed_names).to_set { |name| skeleton(name) }
    end

    def displayed_names
      I18n.available_locales.flat_map do |locale|
        %w[app.name teams.names.stop teams.names.love].map { |key| I18n.t(key, locale: locale).gsub(/[[:punct:]]/, "") }
      end
    end

    # Sans accents : à = a, ç = c, œ = oe…
    def fold(username)
      username.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").gsub(/[#{LETTERS.keys.join}]/o, LETTERS)
    end
  end
end
