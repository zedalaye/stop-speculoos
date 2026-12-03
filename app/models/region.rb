# Région d'un restaurant, déduite du code postal de son adresse, sans service extérieur.
# Clés stables (elles serviront aux filtres) ; noms dans regions.* des traductions.
#
# Le département est donné par les deux premiers chiffres du code postal, les trois premiers
# outre-mer. Quelques communes ont le code postal d'un département voisin : leur région peut
# être celle du voisin. Seuls les départements comptent : les collectivités d'outre-mer
# (codes 975, 986 à 988, et deux codes de la Guadeloupe) et Monaco (980) restent sans région.
module Region
  METROPOLITAN = {
    "auvergne-rhone-alpes" => %w[01 03 07 15 26 38 42 43 63 69 73 74],
    "bourgogne-franche-comte" => %w[21 25 39 58 70 71 89 90],
    "bretagne" => %w[22 29 35 56],
    "centre-val-de-loire" => %w[18 28 36 37 41 45],
    "corse" => %w[20], # 2A et 2B : codes postaux 20000 à 20699
    "grand-est" => %w[08 10 51 52 54 55 57 67 68 88],
    "hauts-de-france" => %w[02 59 60 62 80],
    "ile-de-france" => %w[75 77 78 91 92 93 94 95],
    "normandie" => %w[14 27 50 61 76],
    "nouvelle-aquitaine" => %w[16 17 19 23 24 33 40 47 64 79 86 87],
    "occitanie" => %w[09 11 12 30 31 32 34 46 48 65 66 81 82],
    "pays-de-la-loire" => %w[44 49 53 72 85],
    "provence-alpes-cote-d-azur" => %w[04 05 06 13 83 84]
  }.freeze

  OVERSEAS = {
    "guadeloupe" => %w[971],
    "martinique" => %w[972],
    "guyane" => %w[973],
    "la-reunion" => %w[974],
    "mayotte" => %w[976]
  }.freeze

  # Saint-Barthélemy et Saint-Martin, collectivités, ont des codes postaux de la Guadeloupe.
  OUTSIDE_DEPARTMENTS = %w[97133 97150].freeze

  BY_DEPARTMENT = METROPOLITAN.merge(OVERSEAS).flat_map { |region, departments| departments.map { |department| [ department, region ] } }.to_h.freeze

  ALL = (METROPOLITAN.keys + OVERSEAS.keys).freeze

  # Dernière partie d'une adresse française, dans les langues des suggestions de Google :
  # le pays, ou le département d'outre-mer, sans accents ni casse. Une adresse sans pays,
  # comme les plus anciennes, est lue comme française.
  COUNTRIES = %w[
    france frankreich francia frankrijk franca francja frankrike frankrig
    guadeloupe martinique guyane guyanefrancaise frenchguiana reunion lareunion mayotte
  ].to_set.freeze

  POSTAL_CODE = /(?<![\d.,])(\d{5})(?!\d)/

  # Clé de la région, ou nil : pas de code postal français. Le code postal est dans la
  # dernière partie avant le pays : « 1 place du Marché, 69001 Lyon, France ».
  def self.from_address(address)
    code = locality(address)[POSTAL_CODE, 1]
    from_postal_code(code) if code
  end

  # La ville d'une adresse française (« 69001 Lyon » donne « Lyon »), ou nil : sans code
  # postal, la dernière partie de l'adresse pourrait être n'importe quoi.
  def self.city(address)
    locality(address).then { |part| part.sub(POSTAL_CODE, "").strip.presence if part.match?(POSTAL_CODE) }
  end

  # Dernière partie de l'adresse, avant le pays : « 69001 Lyon ».
  def self.locality(address)
    parts = address.to_s.split(",").map(&:strip).reject(&:empty?)
    parts.pop if parts.size > 1 && COUNTRIES.include?(comparable(parts.last))
    parts.last.to_s
  end
  private_class_method :locality

  def self.from_postal_code(code)
    return if OUTSIDE_DEPARTMENTS.include?(code)

    code.start_with?("97", "98") ? BY_DEPARTMENT[code[0, 3]] : BY_DEPARTMENT[code[0, 2]]
  end

  def self.comparable(text)
    text.unicode_normalize(:nfkd).downcase.gsub(/[^a-z]/, "")
  end
  private_class_method :comparable
end
