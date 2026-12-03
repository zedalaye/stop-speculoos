# Nom « compacté » des restaurants, pour une recherche qui pardonne : sans accents, casse,
# espaces, tirets ni apostrophes, et lettres doublées ramenées à une (« Mamma Mia » et
# « mamamia » donnent « mamamia » ; « L'Atelier » donne « latelier »). Le même calcul sert à
# la requête (Restaurant::Query) ; un test vérifie qu'ils s'accordent.
#
# Colonne calculée par PostgreSQL (STORED) : remplie pour l'existant par cette migration, et
# tenue à jour à chaque écriture, y compris par l'ancienne version de l'application qui tourne
# encore pendant le déploiement (elle ignore la colonne, ses lectures et écritures sont
# inchangées). L'ajout réécrit la table (quelques milliers de lignes) et la verrouille un instant.
#
# Index trigramme (pg_trgm) : extension « de confiance » depuis PostgreSQL 13, que le
# propriétaire de la base peut créer sans être superutilisateur. Si elle manque ou si le rôle
# n'a pas le droit de la créer, la migration continue sans elle : la colonne reste utile (textes
# compactés égaux ou contenus), seule la tolérance aux fautes (trigrammes) est désactivée, et la
# recherche l'écrit dans les journaux. Pour la rattraper : CREATE EXTENSION pg_trgm, puis
# rejouer la création de l'index (voir DEVELOPMENT.md).
class AddCompactNameToRestaurants < ActiveRecord::Migration[8.1]
  ACCENTED = "àáâãäåāçćčèéêëēėęìíîïīñńòóôõöøōśšùúûüūýÿžźżÀÁÂÃÄÅĀÇĆČÈÉÊËĒĖĘÌÍÎÏĪÑŃÒÓÔÕÖØŌŚŠÙÚÛÜŪÝŸŽŹŻ'’-"
  UNACCENTED = "aaaaaaaccceeeeeeeiiiiinnooooooossuuuuuyyzzzaaaaaaaccceeeeeeeiiiiinnooooooossuuuuuyyzzz   "

  def up
    ligatures = %w[œ oe Œ oe æ ae Æ ae].each_slice(2).reduce("name") { |sql, (from, to)| "replace(#{sql}, #{quote(from)}, #{quote(to)})" }
    compact = "regexp_replace(regexp_replace(lower(translate(#{ligatures}, #{quote(ACCENTED)}, #{quote(UNACCENTED)})), '[^[:alnum:]]', '', 'g'), '([a-z])\\1+', '\\1', 'g')"
    add_column :restaurants, :compact_name, :virtual, type: :text, as: compact, stored: true

    if trigram_extension?
      add_index :restaurants, :compact_name, using: :gin, opclass: :gin_trgm_ops, name: "index_restaurants_on_compact_name_trigram"
    else
      say "pg_trgm indisponible : pas d'index trigramme, la recherche tolère les mots collés ou séparés mais pas les fautes."
    end
  end

  def down
    remove_index :restaurants, name: "index_restaurants_on_compact_name_trigram", if_exists: true
    remove_column :restaurants, :compact_name
    # L'extension reste : d'autres usages peuvent en dépendre, et elle ne gêne pas.
  end

  private

  # Active pg_trgm si possible. Un échec (droit manquant, extension absente) annule le seul
  # point de sauvegarde, pas la migration.
  def trigram_extension?
    return true if select_value("SELECT 1 FROM pg_extension WHERE extname = 'pg_trgm'")
    return false unless select_value("SELECT 1 FROM pg_available_extensions WHERE name = 'pg_trgm'")

    connection.transaction(requires_new: true) { execute "CREATE EXTENSION IF NOT EXISTS pg_trgm" }
    true
  rescue ActiveRecord::StatementInvalid => error
    say "CREATE EXTENSION pg_trgm refusé : #{error.message.lines.first.strip}"
    false
  end
end
