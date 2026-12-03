require "test_helper"

# Région déduite du code postal de l'adresse (Region), sans service extérieur.
class RegionTest < ActiveSupport::TestCase
  test "chaque département métropolitain a une région, une seule, la Corse comprise" do
    departments = (1..95).map { |number| format("%02d", number) }
    assert_equal departments.sort, Region::METROPOLITAN.values.flatten.sort
    assert_equal 13, Region::METROPOLITAN.size
    assert_equal "corse", Region.from_postal_code("20000")
    assert_equal "corse", Region.from_postal_code("20600")
    assert_equal({ "ile-de-france" => 8, "occitanie" => 13, "auvergne-rhone-alpes" => 12 },
      Region::METROPOLITAN.slice("ile-de-france", "occitanie", "auvergne-rhone-alpes").transform_values(&:size))
  end

  test "adresses de Google en France métropolitaine, quelle que soit la langue des suggestions" do
    {
      "1 Pl. du Marché, 69001 Lyon, France" => "auvergne-rhone-alpes",
      "3 Av. de la République, 75011 Paris, France" => "ile-de-france",
      "2 Rue de la Gare, 33000 Bordeaux Cedex, Frankreich" => "nouvelle-aquitaine",
      "5 Rue des Arts, 31000 Toulouse, Francia" => "occitanie",
      "10 Cours Napoléon, 20000 Ajaccio, France" => "corse",
      "Pl. Saint-Nicolas, 20200 Bastia, FRANCE" => "corse",
      "12345 Route des Crêtes, 06000 Nice, France" => "provence-alpes-cote-d-azur",
      "8 Quai Kléber, 67000 Strasbourg, França" => "grand-est",
      "1 Rue Lepic, 59000 Lille, France" => "hauts-de-france",
      "Rue de Siam, 29200 Brest, France" => "bretagne",
      # Les plus anciennes, sans pays
      "1 place du Marché, 69001 Lyon" => "auvergne-rhone-alpes"
    }.each { |address, region| assert_equal region, Region.from_address(address), address }
  end

  test "outre-mer : les cinq départements ; les collectivités et Monaco restent sans région" do
    {
      "Rue Frébault, 97110 Pointe-à-Pitre, Guadeloupe" => "guadeloupe",
      "Rue Victor Hugo, 97200 Fort-de-France, Martinique" => "martinique",
      "Av. du Général de Gaulle, 97300 Cayenne, Guyane française" => "guyane",
      "Av. du Général de Gaulle, 97300 Cayenne, French Guiana" => "guyane",
      "Rue de Paris, 97400 Saint-Denis, La Réunion" => "la-reunion",
      "Rue de Paris, 97400 Saint-Denis, Réunion" => "la-reunion",
      "Rue du Commerce, 97600 Mamoudzou, Mayotte" => "mayotte",
      "Rue de la République, 97133 Saint-Barthélemy" => nil,
      "Rue de Hollande, 97150 Saint-Martin" => nil,
      "Rue de la Mer, 97500 Le Bourg, France" => nil,
      "Rue de Sébastopol, 98800 Nouméa, Nouvelle-Calédonie" => nil,
      "2 Av. de Monte-Carlo, 98000 Monaco" => nil
    }.each do |address, region|
      region ? assert_equal(region, Region.from_address(address), address) : assert_nil(Region.from_address(address), address)
    end
  end

  test "inconnue sans code postal français" do
    [
      "Hauptstraße 1, 10115 Berlin, Deutschland",
      "Rue Neuve 1, 1000 Bruxelles, Belgique",
      "Via Roma 1, 00100 Roma RM, Italia",
      "Calle Mayor 1, 28013 Madrid, España",
      "Rue du Rhône 1, 1204 Genève, Suisse",
      "Lyon, France",
      "1 rue sans code, France",
      "Rue X, 00100 Nulle-Part, France",
      "Rue X, 96000 Nulle-Part, France",
      "Rue X, 690011 Lyon, France",
      "France",
      "",
      nil
    ].each { |address| assert_nil Region.from_address(address), address.inspect }
  end

  test "chaque région a son nom dans les deux langues" do
    %i[fr en].each do |locale|
      Region::ALL.each { |region| assert_not_empty I18n.t("regions.#{region}", locale: locale, raise: true) }
      assert_equal Region::ALL.sort, I18n.t("regions", locale: locale).keys.map(&:to_s).sort
    end
  end
end
