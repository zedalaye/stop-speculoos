require "test_helper"
require "open3"

# Complétion d'adresse : Google n'est chargé, et autorisé par la CSP, que sur le formulaire
# d'ajout de restaurant d'une personne connectée. Aucune connexion à Google.
class GooglePlacesTest < ActionDispatch::IntegrationTest
  KEY = "cle-factice".freeze
  SCRIPT = "https://maps.googleapis.com/maps/api/js".freeze

  test "jamais sur les pages publiques ni celles des comptes" do
    with_env("GOOGLE_MAPS_API_KEY" => KEY) do
      [ root_path, restaurants_path, restaurant_path(restaurants(:petit_cafe)), rules_path, sign_in_path, sign_up_path, activate_path,
        new_password_path, new_password_reset_path ].each { |path| assert_without_google(path) }

      get new_restaurant_path
      assert_redirected_to sign_in_path
      assert_no_google
    end
  end

  test "ni sur les autres pages d'une personne connectée" do
    with_env("GOOGLE_MAPS_API_KEY" => KEY) do
      sign_in_as users(:diane)
      [ root_path, restaurants_path, restaurant_path(restaurants(:petit_cafe)), new_restaurant_visit_path(restaurants(:petit_cafe)), visits_path,
        team_path, rules_path, admin_visits_path, admin_restaurants_path, admin_photos_path ].each { |path| assert_without_google(path) }

      post restaurants_path, params: { restaurant: { name: "Chez Léa", address: "1 rue du Test", latitude: 45.1, longitude: 4.1 } }
      assert_redirected_to restaurants_path
      assert_no_google
    end
  end

  test "sur le formulaire d'ajout, y compris refusé" do
    with_env("GOOGLE_MAPS_API_KEY" => KEY) do
      sign_in_as users(:alice)
      get new_restaurant_path
      assert_response :success
      assert_google

      post restaurants_path, params: { restaurant: { name: "", address: "1 rue du Test", latitude: 45.1, longitude: 4.1 } }
      assert_response :unprocessable_entity
      assert_google
      assert_select "input[name='restaurant[address]'][value=?]", "1 rue du Test"

      assert_without_google(root_path)
    end
  end

  test "sans clé, ni script ni source autorisée" do
    with_env("GOOGLE_MAPS_API_KEY" => "") do
      sign_in_as users(:alice)
      assert_without_google(new_restaurant_path)
    end
  end

  # Turbo garde la CSP et les scripts du document : il ne doit ni amener ici, ni en repartir.
  test "le formulaire se charge et se quitte en rechargeant toute la page" do
    sign_in_as users(:alice)
    get root_path
    assert_select "body:not([data-turbo])"
    assert_select "a[href=?][data-turbo=false]", new_restaurant_path
    assert_select "a[href=?]:not([data-turbo=false])", new_restaurant_path, count: 0

    form = -> {
      assert_select "head meta[name=turbo-visit-control][content=reload]"
      assert_select "body[data-turbo=false]"
      assert_select "[data-turbo]", count: 1
    }
    get new_restaurant_path
    form.call
    post restaurants_path, params: { restaurant: { name: "", address: "", latitude: "", longitude: "" } }
    assert_response :unprocessable_entity
    form.call
  end

  test "sans Google, l'attente s'arrête et le champ reste en place" do
    run_controller <<~JS
      const controller = new Controller()
      await controller.connect()
      if (replaced) throw new Error("champ remplacé")
      if (timers < 20) throw new Error("attente trop courte")
    JS
  end

  test "Google arrivé après la page : le champ est remplacé, l'adresse refusée gardée" do
    run_controller <<~JS
      onTimer = () => {
        if (timers === 3) window.google = { maps: {} } // sans Places
        if (timers === 6) window.google.maps.places = {}
      }
      const controller = new Controller()
      await controller.connect()
      if (timers < 6 || !replaced) throw new Error("champ non remplacé")
      const hidden = elements.find((element) => element.type === "hidden")
      if (hidden?.name !== "restaurant[address]" || hidden.value !== "1 rue du Test") throw new Error("adresse perdue")
    JS
  end

  test "aucune trace dans la console du navigateur" do
    Rails.root.glob("app/javascript/**/*.js").each { |path| assert_no_match(/console\.log/, path.read, path.to_s) }
  end

  private

  def assert_without_google(path)
    get path
    assert_response :success, path
    assert_no_google
  end

  def assert_no_google
    assert_no_match(/google|gstatic|#{KEY}/, response.body)
    assert_no_match(/google|gstatic|ggpht|unsafe-inline|blob:/, response.headers["Content-Security-Policy"])
  end

  def assert_google
    script = css_select("script[src^='#{SCRIPT}']").sole
    assert_includes script["src"], "key=#{KEY}"

    policy = response.headers["Content-Security-Policy"].split(";").to_h { |directive| directive.split(" ", 2) }
    assert_equal [ "'self'", "https://maps.googleapis.com", "'nonce-#{script["nonce"]}'" ], policy["script-src"].split
    assert_equal "'self' https://fonts.googleapis.com 'unsafe-inline'", policy["style-src-elem"]
    assert_no_match(/unsafe/, policy["style-src"], "seul style-src-elem est assoupli")
    assert_match %r{\A'self' https://\*\.googleapis\.com }, policy["connect-src"]
    assert_includes policy["img-src"], "https://tile.openstreetmap.org"
  end

  # Exécute le contrôleur Stimulus dans Node, avec un faux document et un temps accéléré.
  def run_controller(scenario)
    require_node
    source = Rails.root.join("app/javascript/controllers/places_autocomplete_controller.js").read.sub(/^import .*$/, "class Controller {}")
    script = <<~JS
      const elements = []
      let timers = 0, replaced = false, onTimer = () => {}
      globalThis.window = globalThis
      globalThis.customElements = { whenDefined: async () => {} }
      globalThis.document = {
        createElement: (name) => {
          const element = { name, style: {}, setAttribute() {}, addEventListener() {}, parentElement: { appendChild() {} } }
          elements.push(element)
          return element
        }
      }
      globalThis.setTimeout = (callback) => {
        if (++timers > 1000) { console.error("attente sans fin"); process.exit(1) }
        onTimer()
        queueMicrotask(callback)
      }
      const { default: Base } = await import("data:text/javascript;base64,#{Base64.strict_encode64(source)}")
      class Controller extends Base {
        element = { isConnected: true }
        addressTarget = { value: "1 rue du Test", placeholder: "", className: "field", replaceWith() { replaced = true } }
      }
      #{scenario}
    JS
    output, status = Open3.capture2e("node", "--input-type=module", stdin_data: script)
    assert status.success?, output
  end

  def require_node
    return if system("node", "--version", out: File::NULL, err: File::NULL)

    flunk "Node est indispensable en CI" if ENV["CI"]
    skip "Node n'est pas installé"
  end
end
