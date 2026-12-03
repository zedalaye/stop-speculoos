require "test_helper"

# Recherche d'un restaurant avant une visite (Restaurant.search) : nom ou ville, sans accents
# ni casse, parmi les restaurants publiés et ceux en attente du même compte. Une requête. Tolérante :
# mots collés ou séparés, lettres doublées (nom compacté), petite faute (trigrammes, pg_trgm).
class RestaurantSearchTest < ActiveSupport::TestCase
  setup do
    @alice, @bob = users(:alice), users(:bob)
    Restaurant.instance_variable_set(:@trigram, nil)
    Restaurant.trigram? # lu une fois par processus : pas dans les requêtes comptées
  end

  test "nom ou ville, sans accents ni casse, tous les mots" do
    oeuf = restaurant("L'Œuf à la Coque", "9 Rue Émile Zola, 42000 Saint-Étienne, France")
    assert_equal [ restaurants(:petit_cafe) ], search("CAFE")
    assert_equal [ restaurants(:petit_cafe) ], search("petit café lyon")
    assert_equal [ restaurants(:brasserie), restaurants(:nouveau) ].sort_by(&:name), search("bordeaux")
    assert_equal [ restaurants(:nouveau) ], search("Chartrons BORDEAUX")
    assert_equal [ oeuf ], search("oeuf")
    assert_equal [ oeuf ], search("saint-etienne")
    assert_equal [ oeuf ], search("ÉMILE  zola")
    assert_empty search("café bordeaux")
    # Une autre ville : le nom, lui, est proche (le restaurant de Lyon passe après ceux qui ont tous les mots).
    assert_equal [ restaurants(:petit_cafe) ], search("Le Petit Café, Paris")
  end

  test "rien à chercher : ni requête vide, ni lettres seules, ni caractères spéciaux" do
    assert_no_queries do
      [ "", "   ", nil, "a b c", "%", "_", "%%", "' --" ].each { |query| assert_equal [ [], false ], Restaurant.search(query, user: @alice) }
    end
    # Ni % ni _ n'arrivent dans LIKE : seuls les lettres et les chiffres sont cherchés.
    assert_equal search("caf"), search("caf%")
  end

  test "ni un restaurant refusé, ni celui d'un autre compte en attente, admin compris" do
    pending = restaurants(:en_attente) # d'Alice
    assert_equal [ pending ], search("Pas Encore", @alice)
    [ @bob, users(:diane), nil ].each { |user| assert_empty search("Pas Encore", user), user&.username }

    pending.reject!
    assert_empty search("Pas Encore", @alice)
    assert_empty search("Pas Encore", users(:diane))

    pending.approve!
    assert_equal [ pending ], search("Pas Encore", @bob)
    unowned = restaurant("Sans Auteur", "1 rue, 75001 Paris", moderated: false)
    assert_empty search("Sans Auteur", nil), unowned.name
  end

  test "pages de 10, dans l'ordre des noms, en une requête chacune" do
    names = Array.new(23) { |n| format("Kermesse %02d", 22 - n) }
    names.each { |name| restaurant(name, "1 rue, 44000 Nantes") }

    results, more = assert_queries_count(1) { Restaurant.search("kermesse", user: @alice) }
    assert_equal names.sort.first(10), results.map(&:name)
    assert more

    results, more = Restaurant.search("kermesse", user: @alice, page: "3")
    assert_equal names.sort.last(3), results.map(&:name)
    assert_not more

    assert_equal [ [], false ], Restaurant.search("kermesse", user: @alice, page: 4)
    assert_equal names.sort.first(10), Restaurant.search("kermesse", user: @alice, page: "-2").first.map(&:name)
    assert_equal Restaurant.search("kermesse", user: @alice, page: Restaurant::SEARCH_MAX_PAGES), Restaurant.search("kermesse", user: @alice, page: 10_000)
  end

  test "texte cherché borné en longueur et en mots" do
    # Coupé à 100 caractères, avant « introuvable » ; 6 mots au plus, le septième est ignoré.
    assert_equal [ restaurants(:petit_cafe) ], search("#{"café " * 30}introuvable")
    assert_equal [ restaurants(:petit_cafe) ], search("petit café lyon marché place du introuvable")
    assert_empty search("petit café lyon marché introuvable")
  end

  test "Mamma Mia : mots séparés, collés ou lettres doublées" do
    mamma = restaurant("Mamma Mia", "1 rue de la Paix, 69002 Lyon")
    [ "Mamma Mia", "mama mia", "mamamia", "mammamia", "MAMMA-MIA", "mamma  mia", "mamma mya", "mama mija" ].each do |query|
      assert_includes search(query), mamma, query
    end
    assert_not_includes search("rosa dos ventos"), mamma
  end

  test "L'Atelier : sans l'apostrophe ni l'espace" do
    atelier = restaurant("L'Atelier", "3 rue du Four, 75006 Paris")
    [ "L'Atelier", "latelier", "l atelier", "L’ATELIER", "atelier", "latellier" ].each { |query| assert_includes search(query), atelier, query }
    assert_empty search("bois dore")
  end

  test "une faute : pizeria (lettre doublée), pizaria (trigrammes)" do
    pizzeria = restaurant("Pizzeria", "5 rue Haute, 31000 Toulouse")
    hut = restaurant("Pizza Hut", "9 avenue Large, 31000 Toulouse")
    assert_equal [ pizzeria ], search("pizeria")
    assert_equal [ pizzeria ], search("pizzzeria")
    assert_equal [ pizzeria ], search("pizaria")
    assert_not_includes search("pizaria"), hut # 0,33 de ressemblance : sous le seuil
    assert_empty search("burger")
    assert_equal [ restaurants(:petit_cafe) ], search("petit cafee")
  end

  test "classement : tous les mots, puis égal, puis contenu, puis proche (du plus au moins)" do
    %w[Mamma\ Mya Mamma\ Miya Le\ Mamma\ Mia\ Lyonnais Mamma\ Mia Mama\ Mia Chez\ Mamamia].each { |name| restaurant(name, "4 rue, 69001 Lyon") }
    # Ajoutés dans le désordre : seul le classement les ordonne.
    assert_equal [ "Chez Mamamia", "Mama Mia", "Mamma Mia", "Le Mamma Mia Lyonnais", "Mamma Miya", "Mamma Mya" ], search("mamamia").map(&:name)
    # « mama mia » : les deux noms qui ont les mots (par nom), puis les mêmes niveaux.
    assert_equal [ "Chez Mamamia", "Mama Mia", "Mamma Mia", "Le Mamma Mia Lyonnais", "Mamma Miya", "Mamma Mya" ], search("mama mia").map(&:name)
  end

  test "la ville se cherche toujours par mot, avec les noms tolérants" do
    mamma = restaurant("Mamma Mia", "1 rue de la Paix, 69002 Lyon")
    assert_equal [ mamma ], search("mamma mia lyon")
    assert_equal [ mamma ], search("mama mia lyon") # trigrammes : le nom domine
    assert_includes search("lyon"), mamma
    assert_equal [ mamma ], search("mamma mia marseille") # le nom est proche, pas la ville : après ceux qui ont tous les mots
    assert_empty search("pizzeria marseille")
  end

  test "ni refusé, ni en attente d'un autre compte, même pour une faute" do
    pending = restaurant("Mamma Mia", "1 rue, 69001 Lyon", moderated: false, user: @alice)
    assert_equal [ pending ], search("mammamia", @alice)
    [ @bob, users(:diane), nil ].each { |user| assert_empty search("mammamia", user), user&.username }
    pending.reject!
    assert_empty search("mammamia", @alice)
    assert_empty Restaurant.matching("pizeria mama", Restaurant.where(id: pending.id)).to_a
  end

  test "la colonne compact_name suit le nom, et la requête la calcule de même" do
    {
      "Mamma Mia" => "mamamia", "L'Atelier" => "latelier", "L’Œuf à la Coque" => "loeufalacoque",
      "Saint-Étienne  Café" => "saintetienecafe", "ÉCOLE 42" => "ecole42", "Aaa 100" => "a100"
    }.each do |name, compact|
      restaurant = restaurant(name, "1 rue, 75001 Paris")
      assert_equal compact, restaurant.reload.compact_name, name
      sql = RestaurantQuery.compact_sql(Restaurant.connection.quote(name))
      assert_equal compact, Restaurant.connection.select_value("SELECT #{sql}"), name
    end
    restaurants(:petit_cafe).update!(name: "Le Café du Port")
    assert_equal "lecafeduport", restaurants(:petit_cafe).reload.compact_name
  end

  test "sans pg_trgm : mots collés ou séparés trouvés, pas les fautes" do
    mamma = restaurant("Mamma Mia", "1 rue, 69001 Lyon")
    pizzeria = restaurant("Pizzeria", "5 rue, 31000 Toulouse")
    Restaurant.instance_variable_set(:@trigram, false)
    assert_equal [ mamma ], search("mamamia")
    assert_equal [ pizzeria ], search("pizeria")
    assert_empty search("pizaria")
    assert_empty search("mama mya")
  end

  test "trois mille restaurants : une requête, bien en dessous de la seconde" do
    now = Time.current
    rows = Array.new(3000) do |n|
      { name: "#{%w[Chez Le La Au Bistrot].fetch(n % 5)} #{%w[Marcel Soleil Port Cèdre Pizzeria Zinc Atelier Comptoir].fetch(n % 8)} #{n}", address: "#{n} rue du Test, #{format("%05d", 1000 + n * 7 % 90_000)} Ville#{n % 40}",
        latitude: 45, longitude: 4, moderated: true, created_at: now, updated_at: now }
    end
    Restaurant.insert_all!(rows)
    restaurant("Pizzeria", "5 rue, 31000 Toulouse")
    Restaurant.search("pizeria", user: @alice) # chauffe (plan, extension)

    [ "pizeria napoli", "pizaria", "chezmarcel", "chez le", "ville12" ].each do |query|
      results = nil
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      assert_queries_count(1) { results = Restaurant.search(query, user: @alice) }
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      assert_operator results.first.size, :>, 0, query
      assert_operator elapsed, :<, 1.0, "#{query} : #{elapsed.round(3)} s"
    end
  end

  private

  def search(query, user = @alice)
    Restaurant.search(query, user: user).first
  end

  def restaurant(name, address, **attributes)
    Restaurant.create!(name: name, address: address, latitude: 45, longitude: 4, moderated: true, **attributes)
  end
end
