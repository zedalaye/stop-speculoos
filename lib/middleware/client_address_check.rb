# Refuse (400) une requête dont les en-têtes donnent des adresses de client contradictoires.
# Placé avant le journal des requêtes, premier à lire cette adresse.
class ClientAddressCheck
  def initialize(app)
    @app = app
  end

  def call(env)
    env["action_dispatch.remote_ip"].to_s
    @app.call(env)
  rescue ActionDispatch::RemoteIp::IpSpoofAttackError
    [ 400, { "content-type" => "text/plain; charset=utf-8" }, [ "Bad Request" ] ]
  end
end
