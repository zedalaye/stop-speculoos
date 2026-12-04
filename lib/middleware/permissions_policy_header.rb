# En-tête Permissions-Policy sur toutes les réponses, pages d'erreur et fichiers compris : seule la
# page elle-même peut demander la position (« Je suis au restaurant ») ; ni caméra ni micro (les
# champs photo passent par l'appareil photo du téléphone, pas par la page). Rails n'écrit que
# l'ancien Feature-Policy.
class PermissionsPolicyHeader
  VALUE = "geolocation=(self), camera=(), microphone=()".freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, body = @app.call(env)
    headers["permissions-policy"] ||= VALUE
    [ status, headers, body ]
  end
end
