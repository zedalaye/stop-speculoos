require "test_helper"

# Recherche d'un restaurant avant une visite (Restaurant.search) : nom ou ville, sans accents
# ni casse, parmi les restaurants publiés et ceux en attente du même compte. Une requête.
class RestaurantSearchTest < ActiveSupport::TestCase
  setup { @alice, @bob = users(:alice), users(:bob) }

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
    assert_empty search("Le Petit Café, Paris")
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

  private

  def search(query, user = @alice)
    Restaurant.search(query, user: user).first
  end

  def restaurant(name, address, **attributes)
    Restaurant.create!(name: name, address: address, latitude: 45, longitude: 4, moderated: true, **attributes)
  end
end
