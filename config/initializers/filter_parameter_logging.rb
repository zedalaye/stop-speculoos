# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc
]

# Saisies des formulaires. Noms entiers, pour que les identifiants (restaurant_id, id de la
# photo…) restent dans les journaux et servent au diagnostic. new_photos couvre aussi les noms
# de fichiers. Une nouvelle saisie s'ajoute ici et au test (test/integration/form_logs_test.rb).
Rails.application.config.filter_parameters += [
  /\A(?:comment|username|team|new_photos|age_confirmed)\z/,
  # Recherche d'un restaurant (nom ou ville), lieu choisi chez Google et sa position, partout ;
  # position et précision envoyées par « Je suis au restaurant » (RestaurantsController#nearby).
  /\A(?:q|google_place_id|latitude|longitude|accuracy)\z/,
  /\A(?:accompaniment|accompaniment_rating|enthusiasm|atmosphere|welcome|attentiveness|ending)\z/,
  # Champs du restaurant, sous leur clé seulement : « name » seul masquerait trop.
  /\Arestaurant\.(?:name|address|latitude|longitude)\z/
]
