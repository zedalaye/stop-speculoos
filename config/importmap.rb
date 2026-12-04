# Pin npm packages by running ./bin/importmap

pin "application"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"
pin_all_from "app/javascript/photos", under: "photos"
pin_all_from "app/javascript/places", under: "places"
pin_all_from "app/javascript/share", under: "share"

# Carte : vendor/javascript/leaflet.js et vendor/assets/leaflet (voir DEVELOPMENT.md)
pin "leaflet" # @1.9.4
