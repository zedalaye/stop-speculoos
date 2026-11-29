require "test_helper"
require "open3"

# Complétion d'adresse : Google n'est autorisé par la CSP que sur le formulaire d'ajout de
# restaurant d'une personne connectée, et n'y est chargé qu'après un clic. Aucune connexion à
# Google.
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
        account_path, new_account_deletion_path, rules_path, admin_visits_path, admin_restaurants_path, admin_photos_path ].each { |path| assert_without_google(path) }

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
      assert_google_on_click

      post restaurants_path, params: { restaurant: { name: "", address: "1 rue du Test", latitude: 45.1, longitude: 4.1 } }
      assert_response :unprocessable_entity
      assert_google_on_click
      assert_select "input[name='restaurant[address]'][value=?]", "1 rue du Test"

      assert_without_google(root_path)
    end
  end

  test "sans clé, ni script ni source autorisée, ni bouton" do
    with_env("GOOGLE_MAPS_API_KEY" => "") do
      sign_in_as users(:alice)
      assert_without_google(new_restaurant_path)
      assert_select "main button[type=button]", count: 0
      assert_select "[hidden] input[name='restaurant[address]']"
      assert_select "#address-help", "L'adresse se choisit dans les suggestions de Google."
    end
  end

  test "avant le clic : le bouton caché sans JavaScript, ce qu'il fait, et le champ d'adresse" do
    with_env("GOOGLE_MAPS_API_KEY" => KEY) do
      sign_in_as users(:alice)
      { "fr" => [ "Chercher une adresse", "En cliquant, ton navigateur contacte Google.", "L'adresse se choisit dans les suggestions de Google." ],
        "en" => [ "Search for an address", "When you click, your browser contacts Google.", "The address is chosen from Google's suggestions." ] }.each do |locale, (button, notice, help)|
        get new_restaurant_path, headers: { "Accept-Language" => locale }
        assert_select "[hidden] button[type=button][aria-describedby=google-notice][data-action='places-autocomplete#search']", button
        assert_select "#google-notice", notice
        assert_select "[hidden] > input[type=text][name='restaurant[address]'][aria-describedby=address-help]"
        assert_select "noscript", /JavaScript/
        assert_select "#address-help", help
        assert_no_match(/translation[ _]missing/i, response.body)
      end
    end
  end

  # La position vient de Google : une adresse tapée seule, sans JavaScript ou sans Google, est
  # refusée sans rien perdre.
  test "une adresse sans position est refusée, la saisie reste" do
    sign_in_as users(:alice)
    [ { latitude: "", longitude: "" }, {} ].each do |position|
      assert_no_difference -> { Restaurant.count } do
        post restaurants_path, params: { restaurant: { name: "Chez Léa", address: "1 rue du Test", **position } }
      end
      assert_response :unprocessable_entity
      assert_select "input[name='restaurant[name]'][value=?]", "Chez Léa"
      assert_select ":not([hidden]) > input[name='restaurant[address]'][value=?]", "1 rue du Test"
      assert_select "#address-help", "L'adresse se choisit dans les suggestions de Google."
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

  test "avant le clic, rien n'est demandé à Google" do
    run_controller <<~JS
      controller.connect()
      if (!controller.fieldTarget.hidden) throw new Error("champ montré")
      if (controller.consentTarget.hidden) throw new Error("bouton resté caché")
      if (elements.length || timers || replaced) throw new Error("chargé sans clic")
    JS
  end

  test "après le clic : un seul script, avec le nonce de la page, puis le champ est remplacé" do
    run_controller <<~JS
      onTimer = () => {
        if (timers === 3) window.google = { maps: {} } // sans Places
        if (timers === 6) window.google.maps.places = {}
      }
      controller.connect()
      const first = controller.search()
      if (controller.buttonTarget["aria-disabled"] !== "true") throw new Error("bouton pas occupé")
      await Promise.all([ first, controller.search() ])
      const { src, nonce } = appended[0]
      if (appended.length !== 1 || src !== "https://google.test/script" || nonce !== "nonce-de-la-page") throw new Error(JSON.stringify(appended))
      if (timers < 6 || !replaced) throw new Error("champ non remplacé")
      if (!controller.consentTarget.hidden || controller.fieldTarget.hidden || focused.at(-1) !== "gmp-place-autocomplete") throw new Error("focus perdu")
      const hidden = elements.find((element) => element.type === "hidden")
      if (hidden?.name !== "restaurant[address]" || hidden.value !== "1 rue du Test") throw new Error("adresse perdue")
    JS
  end

  test "Google ne répond pas : l'attente s'arrête, le champ reste, un autre clic attend encore" do
    run_controller <<~JS
      controller.connect()
      await controller.search()
      if (replaced) throw new Error("champ remplacé")
      if (timers < 20) throw new Error("attente trop courte")
      if (controller.statusTarget.textContent !== "Indisponible" || controller.consentTarget.hidden) throw new Error("rien n'est dit")
      if ("aria-disabled" in controller.buttonTarget) throw new Error("bouton bloqué")

      window.google = { maps: { places: {} } }
      await controller.search()
      if (!replaced || appended.length !== 1 || controller.statusTarget.textContent !== "") throw new Error("pas de second essai")
    JS
  end

  test "script bloqué : dit tout de suite, un autre clic le redemande" do
    run_controller <<~JS
      onTimer = () => { if (timers === 2) appended[0].onerror() }
      await controller.search()
      if (timers > 5 || replaced || controller.statusTarget.textContent !== "Indisponible") throw new Error("attente inutile")
      onTimer = () => { window.google = { maps: { places: {} } } }
      await controller.search()
      if (!replaced || appended.length !== 2) throw new Error("pas de second essai")
    JS
  end

  test "une adresse retapée à la main n'a plus la position de l'ancienne" do
    run_controller <<~JS
      controller.forgetPosition()
      if (controller.latitudeTarget.value !== "" || controller.longitudeTarget.value !== "") throw new Error("position gardée")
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

  # Autorisé, mais pas chargé : la page n'a que l'adresse du script, dans un attribut.
  def assert_google_on_click
    url = css_select("form[data-controller=places-autocomplete]").sole["data-places-autocomplete-script-value"]
    assert url.start_with?("#{SCRIPT}?"), url
    assert_includes url, "key=#{KEY}"
    css_select("script, link, iframe, img").each { |tag| assert_no_match(/google|gstatic/, tag.to_s) }
    assert_equal 1, response.body.scan(/google[a-z]*\.com/).size
    assert_no_match(/google/, response.headers["Link"].to_s)

    policy = response.headers["Content-Security-Policy"].split(";").to_h { |directive| directive.split(" ", 2) }
    assert_equal [ "'self'", "https://maps.googleapis.com", "'nonce-#{css_select("meta[name=csp-nonce]").sole["content"]}'" ], policy["script-src"].split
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
      const elements = [], appended = [], focused = []
      let timers = 0, replaced = false, onTimer = () => {}
      globalThis.window = globalThis
      globalThis.customElements = { whenDefined: async () => {} }
      const fake = (name) => ({
        name, style: {}, parentElement: { appendChild() {} }, addEventListener() {}, focus() { focused.push(name) }, remove() {},
        setAttribute(key, value) { this[key] = value }, removeAttribute(key) { delete this[key] }
      })
      globalThis.document = {
        createElement: (name) => elements[elements.push(fake(name)) - 1],
        querySelector: (selector) => selector === "meta[name=csp-nonce]" ? { content: "nonce-de-la-page" } : null,
        head: { appendChild: (element) => appended.push(element) }
      }
      globalThis.setTimeout = (callback) => {
        if (++timers > 1000) { console.error("attente sans fin"); process.exit(1) }
        onTimer()
        queueMicrotask(callback)
      }
      const { default: Base } = await import("data:text/javascript;base64,#{Base64.strict_encode64(source)}")
      class Controller extends Base {
        element = { isConnected: true }
        addressTarget = { value: "1 rue du Test", className: "field", replaceWith() { replaced = true } }
        consentTarget = { hidden: true }
        fieldTarget = { hidden: true }
        hasConsentTarget = true
        buttonTarget = fake("bouton")
        searchTarget = fake("recherche")
        statusTarget = {}
        latitudeTarget = { value: "45" }
        longitudeTarget = { value: "4" }
        scriptValue = "https://google.test/script"
        placeholderValue = "Commence"
        unavailableValue = "Indisponible"
      }
      const controller = new Controller()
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
