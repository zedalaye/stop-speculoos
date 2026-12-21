# Nettoie les textes libres avant envoi : messages d'erreur, avertissements, chemins et SQL.
module ErrorTracking
  module Redaction
    MASK = "[masqué]".freeze
    MAX_LENGTH = 500

    EMAIL = /[\p{L}\p{N}._%+\-]+(?:@|%40)[\p{L}\p{N}.\-]+/i
    IPV4 = /(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])/
    IPV6 = /(?<![\w:])(?=[\h:]*\d)(?:\h{0,4}:){2,7}\h{1,4}(?![\w:])/
    # « token=… », « password: … », « Bearer … » : tout ce qui suit.
    CREDENTIAL = /((?:\b|_)(?:password|passwd|pwd|mot de passe|token|secret|api_?key|authorization|cookie)\b["']?\s*(?:=>|=|:)\s*|\bbearer\s+).+/i
    # Longue suite de caractères : jeton, empreinte, identifiant opaque.
    OPAQUE = /[A-Za-z0-9_\-+=]{16,}/

    # Un guillemet ouvrant (pas une apostrophe dans un mot), ou le début d'un objet inspecté.
    OPENING = /(?<![\p{L}\p{N}])["'`‘“«]|#<|=\(/
    # Après ces mots, ce qui est entre guillemets nomme du code ou le schéma, pas une saisie.
    NAMING = /\b(?:method|variable|constant|relation|column|constraint|table|index|sequence|attribute|template|partial)\s+\z/i
    NAME = /\A(["'`])[\w.?!=:\[\]]{1,80}\1/
    SQL_STATEMENT = /\b(?:SELECT\s.+?\sFROM|INSERT\s+INTO|UPDATE\s+\S+\s+SET|DELETE\s+FROM|WHERE)\b/

    class << self
      # La première ligne seulement : les suivantes (DETAIL, LINE, CONTEXT, valeurs liées)
      # citent les valeurs. Tout ce qui est entre guillemets est masqué, jusqu'à la fin de
      # la ligne, sauf un nom de méthode, de colonne, de contrainte…
      def message(text)
        line = text.to_s.scrub.each_line.find { |candidate| !candidate.strip.empty? }.to_s.strip
        line = line[0, MAX_LENGTH * 2]
        if (statement = line.index(SQL_STATEMENT))
          line = "#{line[0, statement]}#{MASK}"
        end
        secrets(mask_quoted(line))[0, MAX_LENGTH]
      end

      # Chemin demandé, sans paramètres ; tout ce qui suit une adresse à jeton est masqué.
      def path(path)
        sensitive = false
        segments = path.to_s.split(/[?#]/).first.to_s.split("/", -1).map do |segment|
          next segment if segment.empty?
          next "[jeton]" if sensitive

          decoded = URI::DEFAULT_PARSER.unescape(segment).scrub
          sensitive = decoded.match?(/\A(?:activate|new_password|password_resets?|reset|confirm\w*|unsubscribe)\z/i)
          decoded.length > 40 || decoded.match?(/[\s"'<>]/) ? MASK : secrets(decoded)
        end
        segments.join("/")[0, MAX_LENGTH]
      end

      SQL_TOKEN = %r{
        (?<identifier>"(?:[^"]|"")*") |
        (?<string>E'(?:[^'\\]|\\.|'')*' | '(?:[^']|'')*' | (?<tag>\$[A-Za-z_]*\$).*?\k<tag>) |
        (?<comment>/\*.*?\*/ | --[^\n]*) |
        (?<number>(?<![\w$])\d+(?:\.\d+)?(?:e[+\-]?\d+)?(?!\w))
      }mxi

      # La forme de la requête, sans aucune valeur.
      def sql(statement)
        shape = statement.to_s.scrub.gsub(SQL_TOKEN) do
          match = Regexp.last_match
          match[:identifier] || (match[:comment] ? " " : "?")
        end
        # Une apostrophe restante : découpage incertain, rien ne part.
        return "[requête retirée]" if shape.gsub(/"[^"]*"/, "").include?("'")

        shape.squish[0, 2000]
      end

      private

      def mask_quoted(line)
        position = 0
        while (opening = line.index(OPENING, position))
          name = line[opening..][NAME]
          return "#{line[0, opening]}#{MASK}" unless name && line[0, opening].match?(NAMING)

          position = opening + name.length
        end
        line
      end

      def secrets(text)
        text.gsub(EMAIL, "[e-mail]")
          .gsub(CREDENTIAL) { "#{Regexp.last_match(1)}#{MASK}" }
          .gsub(IPV4, "[ip]").gsub(IPV6, "[ip]")
          .gsub(OPAQUE) { |word| word.match?(/\d/) && word.match?(/[A-Za-z]/) || word.include?("--") ? "[jeton]" : word }
      end
    end
  end
end
