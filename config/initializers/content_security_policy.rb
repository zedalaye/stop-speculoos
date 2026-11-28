# Politique de sécurité du contenu (CSP) :
# https://guides.rubyonrails.org/security.html#content-security-policy-header
#
# - Leaflet vient de deux CDN, limités au dossier de sa version (config/importmap.rb
#   et layouts/application.html.erb) ; les tuiles viennent d'OpenStreetMap.
# - Google Places n'est autorisé que si sa clé est définie.
# - Scripts et styles en ligne : seulement avec le nonce de la page. Pas d'attribut
#   style="" dans les vues ni dans le HTML construit en JavaScript.
#
# Appliquée en test et en production, seulement signalée dans la console en
# développement (letter_opener_web). CSP_REPORT_ONLY=1 la passe en simple signalement,
# CSP_REPORT_ONLY=0 l'applique partout.
Rails.application.configure do
  google = ENV["GOOGLE_MAPS_API_KEY"].present?

  config.content_security_policy do |policy|
    policy.default_src     :self
    policy.base_uri        :none
    policy.object_src      :none
    policy.form_action     :self
    policy.frame_ancestors :self
    policy.frame_src       :self, *(google ? [ "https://*.google.com" ] : [])
    policy.script_src      :self, "https://cdn.jsdelivr.net/npm/leaflet@1.9.4/", *(google ? [ "https://maps.googleapis.com" ] : [])
    policy.style_src       :self, "https://unpkg.com/leaflet@1.9.4/"
    # Google Places insère des éléments <style> sans nonce (les attributs restent bloqués).
    policy.style_src_elem  :self, "https://unpkg.com/leaflet@1.9.4/", "https://fonts.googleapis.com", :unsafe_inline if google
    policy.img_src         :self, :data, "https://tile.openstreetmap.org", "https://*.tile.openstreetmap.org",
      *(google ? %w[https://*.googleapis.com https://*.gstatic.com https://*.google.com https://*.ggpht.com https://*.googleusercontent.com] : [])
    policy.font_src        :self, *(google ? [ "https://fonts.gstatic.com" ] : [])
    policy.connect_src     :self, *(google ? %w[https://*.googleapis.com https://*.gstatic.com https://*.google.com] : [])
    policy.worker_src      :self, *(google ? [ :blob ] : [])
  end

  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src style-src]

  config.content_security_policy_report_only =
    case ENV["CSP_REPORT_ONLY"]
    when "1" then true
    when "0" then false
    else Rails.env.development?
    end
end
