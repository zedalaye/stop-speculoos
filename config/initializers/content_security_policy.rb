# Politique de sécurité du contenu (CSP) :
# https://guides.rubyonrails.org/security.html#content-security-policy-header
#
# - Leaflet est hébergé ici (vendor/) ; les tuiles viennent d'OpenStreetMap.
# - Google Places n'est autorisé que là où il sert (app/controllers/concerns/google_places.rb).
# - Scripts et styles en ligne : seulement avec le nonce de la page. Pas d'attribut
#   style="" dans les vues ni dans le HTML construit en JavaScript.
#
# Appliquée en test et en production, seulement signalée dans la console en
# développement (letter_opener_web). CSP_REPORT_ONLY=1 la passe en simple signalement,
# CSP_REPORT_ONLY=0 l'applique partout.
Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src     :self
    policy.base_uri        :none
    policy.object_src      :none
    policy.form_action     :self
    policy.frame_ancestors :self
    policy.frame_src       :self
    policy.script_src      :self
    policy.style_src       :self
    policy.img_src         :self, :data, "https://tile.openstreetmap.org", "https://*.tile.openstreetmap.org"
    policy.font_src        :self
    policy.connect_src     :self
    policy.worker_src      :self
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
