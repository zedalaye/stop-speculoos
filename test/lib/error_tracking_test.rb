require "test_helper"

# Masquage des textes libres et réglages du suivi (lib/error_tracking).
class ErrorTrackingRulesTest < ActiveSupport::TestCase
  test "les messages gardent leur sens, pas les valeurs" do
    {
      "undefined method 'name' for nil" => "undefined method 'name' for nil",
      %(PG::UniqueViolation: ERROR:  duplicate key value violates unique constraint "index_users_on_email"\nDETAIL:  Key (email)=(a@b.fr) already exists.) =>
        %(PG::UniqueViolation: ERROR:  duplicate key value violates unique constraint "index_users_on_email"),
      %(PG::UndefinedTable: ERROR:  relation "users" does not exist\nLINE 1: SELECT 'x') => %(PG::UndefinedTable: ERROR:  relation "users" does not exist),
      %(ERROR:  invalid input syntax for type integer: "un très bon café" suite) => "ERROR:  invalid input syntax for type integer: [masqué]",
      %(ERROR: value "a"b secret" is out of range) => "ERROR: value [masqué]",
      "invalid value for Integer(): \"ma note\"" => "invalid value for Integer(): [masqué]",
      %(missing value for :id in SELECT * FROM visits WHERE comment = 'ma note') => "missing value for :id in [masqué]",
      %(Validation failed for #<Visit comment: "ma note">) => "Validation failed for [masqué]",
      "L'envoi à jeanne.durand+cafe@exemple.fr a échoué" => "L'envoi à [e-mail] a échoué",
      "refus : token=abc.def" => "refus : token=[masqué]",
      "en-tête Authorization: Bearer abc123" => "en-tête Authorization: [masqué]",
      "lien eyJfcmFpbHMiOnsiZGF0YSI6MX19--0f3a9c expiré" => "lien [jeton] expiré",
      "clé 0123456789abcdef0123 inconnue" => "clé [jeton] inconnue",
      "connexion depuis 203.0.113.7 et 2001:db8::1:2 refusée" => "connexion depuis [ip] et [ip] refusée",
      "ActiveSupport::MessageEncryptor::InvalidMessage" => "ActiveSupport::MessageEncryptor::InvalidMessage",
      "Net::SMTPAuthenticationError" => "Net::SMTPAuthenticationError"
    }.each { |text, expected| assert_equal expected, ErrorTracking::Redaction.message(text), text.inspect }
  end

  test "le SQL garde sa forme, sans aucune valeur" do
    {
      %(SELECT "users".* FROM "users" WHERE "users"."email" = 'a@b.fr' LIMIT 1) => %(SELECT "users".* FROM "users" WHERE "users"."email" = ? LIMIT ?),
      %(UPDATE "visits" SET "comment" = 'l''été -- chaud', "welcome" = -1.5 WHERE "id" = $1) => %(UPDATE "visits" SET "comment" = ?, "welcome" = -? WHERE "id" = $1),
      %(SELECT E'a\\'b secret', $$autre secret$$ /* note */ -- fin) => "SELECT ?, ?",
      %(SELECT 'sans fin) => "[requête retirée]"
    }.each { |statement, expected| assert_equal expected, ErrorTracking::Redaction.sql(statement), statement }
  end

  test "le chemin perd ses paramètres et ses jetons" do
    {
      "/restaurants/12" => "/restaurants/12",
      "/visits/4/photos/9/thumb?q=secret" => "/visits/4/photos/9/thumb",
      "/activate/abc/def" => "/activate/[jeton]/[jeton]",
      "/unsubscribe/abc" => "/unsubscribe/[jeton]",
      "/new_password#secret" => "/new_password",
      "/x/0123456789abcdef0123" => "/x/[jeton]",
      "/restaurants/jeanne%40exemple.fr" => "/restaurants/[e-mail]",
      "/restaurants/ma%20note" => "/restaurants/[masqué]"
    }.each { |path, expected| assert_equal expected, ErrorTracking::Redaction.path(path), path }
  end

  test "part des requêtes mesurées : 0.2 par défaut ou si la valeur est illisible" do
    { nil => 0.2, "" => 0.2, "beaucoup" => 0.2, "2" => 0.2, "-1" => 0.2, "NaN" => 0.2, "0" => 0.0, "1" => 1.0, " 0.05 " => 0.05 }
      .each { |value, rate| assert_equal rate, ErrorTracking.traces_sample_rate(value), value.inspect }
  end

  test "ni la sonde ni les fichiers ne sont mesurés, les jobs le sont" do
    assert_equal 0.0, ErrorTracking.sample({ env: { "PATH_INFO" => "/up" } }, 0.5)
    assert_equal 0.0, ErrorTracking.sample({ env: { "PATH_INFO" => "/assets/application.css" } }, 0.5)
    assert_equal 0.5, ErrorTracking.sample({ env: { "PATH_INFO" => "/restaurants" } }, 0.5)
    assert_equal 0.5, ErrorTracking.sample({ parent_sampled: true }, 0.5)
  end

  test "la version est le commit du fichier REVISION, sinon rien" do
    Dir.mktmpdir do |directory|
      file = File.join(directory, "REVISION")
      assert_nil ErrorTracking.revision(file)
      File.write(file, "0123abc\n")
      assert_equal "0123abc", ErrorTracking.revision(file)
    end
  end
end
