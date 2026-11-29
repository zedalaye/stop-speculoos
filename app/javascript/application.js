// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import { Turbo } from "@hotwired/turbo-rails"
import "controllers"

// Pendant l'envoi, le bouton reste au clavier : désactivé, il perdrait le focus.
Turbo.config.forms.submitter = "aria-disabled"
