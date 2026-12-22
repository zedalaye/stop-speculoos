require "test_helper"
require "open3"

# Complétion d'adresse : Google n'est autorisé par la CSP que sur la page d'une nouvelle visite
# sans restaurant choisi, d'une personne connectée, et n'y est chargé qu'après un clic. Aucune
# connexion à Google.
class GooglePlacesTest < ActionDispatch::IntegrationTest
  KEY = "cle-factice".freeze
  SCRIPT = "https://maps.googleapis.com/maps/api/js".freeze

  test "jamais sur les pages publiques ni celles des comptes" do
    with_env("GOOGLE_MAPS_API_KEY" => KEY) do
      # Sans compte, la page d'une nouvelle visite ne cherche que dans l'app.
      [ root_path, restaurants_path, restaurant_path(restaurants(:petit_cafe)), rules_path, sign_in_path, sign_up_path, activate_path,
        new_password_path, new_password_reset_path, new_visit_path, new_visit_path(q: "cafe"), new_restaurant_visit_path(restaurants(:petit_cafe)) ].each { |path| assert_without_google(path) }

      get "/restaurants/new"
      assert_response :redirect
      assert_no_google
    end
  end

  test "ni sur les autres pages d'une personne connectée" do
    with_env("GOOGLE_MAPS_API_KEY" => KEY) do
      sign_in_as users(:diane)
      [ root_path, restaurants_path, restaurant_path(restaurants(:petit_cafe)), new_restaurant_visit_path(restaurants(:petit_cafe)), visits_path,
        account_path, new_account_deletion_path, rules_path, admin_visits_path, admin_restaurants_path, admin_photos_path ].each { |path| assert_without_google(path) }
    end
  end

  test "sur la nouvelle visite sans restaurant, avant et après une recherche, y compris refusée" do
    with_env("GOOGLE_MAPS_API_KEY" => KEY) do
      sign_in_as users(:alice)
      # Avant une recherche, pour « Chercher autour de moi chez Google » : le formulaire est caché.
      get new_visit_path
      assert_response :success
      assert_google_on_click
      assert_select "#new-restaurant[hidden] form[data-controller~=places-autocomplete]"
      assert_select "#nearby[hidden] #nearby-google[hidden] button[type=button][data-action='nearby#searchGoogle'][aria-describedby=nearby-google-notice]",
        "Chercher autour de moi chez Google"
      assert_select "#nearby-google-notice", "En cliquant, ton navigateur envoie ta position à Google."

      get new_visit_path(q: "introuvable")
      assert_select "#new-restaurant:not([hidden])"
      assert_response :success
      assert_google_on_click

      post visits_path, params: { restaurant: { name: "", address: "1 rue du Test", latitude: 45.1, longitude: 4.1 }, visit: { accompaniment: "nothing" } }
      assert_response :unprocessable_entity
      assert_google_on_click
      assert_select "input[name='restaurant[address]'][value=?]", "1 rue du Test"

      assert_without_google(root_path)
    end
  end

  test "sans clé, ni script ni source autorisée, ni bouton" do
    with_env("GOOGLE_MAPS_API_KEY" => "") do
      sign_in_as users(:alice)
      assert_without_google(new_visit_path)
      assert_select "#new-restaurant, #nearby-google", count: 0
      assert_select "#nearby button[data-action='nearby#locate']"
      assert_without_google(new_visit_path(q: "introuvable"))
      assert_select "#nearby-google", count: 0
      # Seuls restent les boutons de « Je suis au restaurant », sans Google.
      assert_equal %w[nearby#locate], css_select("main button[type=button]").map { |button| button["data-action"] }
      assert_select "[hidden] input[name='restaurant[address]']"
      assert_select "#address-help", "L'adresse se choisit dans les suggestions de Google."
    end
  end

  test "avant le clic : le bouton caché sans JavaScript, ce qu'il fait, et le champ d'adresse" do
    with_env("GOOGLE_MAPS_API_KEY" => KEY) do
      sign_in_as users(:alice)
      { "fr" => [ "Chercher une adresse", "En cliquant, ton navigateur contacte Google.", "L'adresse se choisit dans les suggestions de Google." ],
        "en" => [ "Search for an address", "When you click, your browser contacts Google.", "The address is chosen from Google's suggestions." ] }.each do |locale, (button, notice, help)|
        get new_visit_path(q: "introuvable"), headers: { "Accept-Language" => locale }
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
        post visits_path, params: { restaurant: { name: "Chez Léa", address: "1 rue du Test", **position }, visit: { accompaniment: "nothing" } }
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
    assert_select "a[href=?][data-turbo=false]", new_visit_path, minimum: 2
    assert_select "a[href=?]:not([data-turbo=false])", new_visit_path, count: 0

    form = -> {
      assert_select "head meta[name=turbo-visit-control][content=reload]"
      assert_select "body[data-turbo=false]"
      assert_select "[data-turbo]:not([href='#{new_visit_path}'])", count: 1
    }
    get new_visit_path
    form.call
    get new_visit_path(q: "Café", page: 2)
    form.call
    post visits_path, params: { restaurant: { name: "", address: "", latitude: "", longitude: "" }, visit: { accompaniment: "nothing" } }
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

  test "lieu choisi : identifiant, suite du formulaire, et restaurant déjà dans l'app proposé en texte" do
    run_controller <<~JS
      Object.assign(controller, {
        hasDetailsTarget: true, detailsTarget: { hidden: true }, hasPlaceIdTarget: true, placeIdTarget: { value: "" },
        hasNameTarget: true, nameTarget: { value: "" }, hasLatitudeTarget: true, hasLongitudeTarget: true,
        hasKnownTarget: true, knownTarget: { hidden: true }, knownNameTarget: {}, knownAddressTarget: {}, knownLinkTarget: {},
        lookupValue: "/restaurants/place", chosenValue: "Choisi", autocompleteElement: fake("gmp-place-autocomplete")
      })
      const requests = []
      let answer = { ok: true, json: async () => ({ name: "<b>Le Petit Café</b>", address: "1 place", url: "/restaurants/1/visits/new" }) }
      globalThis.fetch = async (url, options) => { requests.push([ url, options ]); return answer }
      const place = { id: "ChIJ-a_b", displayName: "Chez Léa", formattedAddress: "2 rue, 69001 Lyon, France",
        location: { lat: () => 45.7, lng: () => 4.8 }, fetchFields: async () => {} }
      const select = () => controller.handlePlaceSelect({ toPlace: () => place })

      await select()
      if (controller.placeIdTarget.value !== "ChIJ-a_b" || controller.nameTarget.value !== "Chez Léa") throw new Error("lieu non repris")
      if (controller.latitudeTarget.value !== 45.7 || controller.longitudeTarget.value !== 4.8) throw new Error("position non reprise")
      if (controller.detailsTarget.hidden || controller.statusTarget.textContent !== "Choisi") throw new Error("suite cachée")
      const [ url, options ] = requests[0]
      if (url !== "/restaurants/place" || options.method !== "POST" || options.credentials !== "same-origin") throw new Error(url)
      if (options.body.toString() !== "google_place_id=ChIJ-a_b&latitude=45.7&longitude=4.8") throw new Error(options.body.toString())
      if (options.headers["X-CSRF-Token"] !== "jeton-de-la-page") throw new Error("sans jeton")
      if (controller.knownTarget.hidden || controller.knownNameTarget.textContent !== "<b>Le Petit Café</b>") throw new Error("pas proposé")
      if (controller.knownLinkTarget.href !== "/restaurants/1/visits/new") throw new Error("lien")

      // Un restaurant pas encore relu : le serveur ne donne que le lien, le nom est celui de Google.
      answer = { ok: true, json: async () => ({ url: "/restaurants/2/visits/new" }) }
      await select()
      if (controller.knownTarget.hidden || controller.knownNameTarget.textContent !== "Chez Léa" || controller.knownAddressTarget.textContent !== "2 rue, 69001 Lyon, France") throw new Error("lieu de Google")

      for (const other of [ "//ailleurs.test/", "https://ailleurs.test/", "javascript:alert(1)", 12 ]) {
        answer = { ok: true, json: async () => ({ name: "x", address: "y", url: other }) }
        await select()
        if (!controller.knownTarget.hidden) throw new Error(`lien suivi : ${other}`)
      }
      answer = { ok: false }
      await select()
      if (!controller.knownTarget.hidden) throw new Error("404 proposé")
      // Renvoyé vers la connexion (page HTML), ou réseau coupé : rien de proposé, pas d'erreur.
      answer = { ok: true, redirected: true, json: async () => { throw new SyntaxError("HTML") } }
      await select()
      if (!controller.knownTarget.hidden) throw new Error("renvoi proposé")
      const fetchBefore = globalThis.fetch
      globalThis.fetch = async (url, options) => { requests.push([ url, options ]); throw new TypeError("réseau") }
      await select()
      if (!controller.knownTarget.hidden) throw new Error("panne proposée")
      globalThis.fetch = fetchBefore

      const location = place.location
      place.location = undefined
      await select()
      if (requests.length !== 9 || !controller.knownTarget.hidden) throw new Error("demandé sans position")
      place.location = location

      place.id = undefined
      await select()
      if (requests.length !== 9 || controller.placeIdTarget.value !== "") throw new Error("demandé sans identifiant")

      controller.placeIdTarget.value = "ChIJ"
      controller.forgetPosition()
      if (controller.placeIdTarget.value !== "") throw new Error("identifiant gardé")
    JS
  end

  test "autour de moi : le même script, chargé au clic, une recherche à proximité de restaurants, puis le lieu suit le même parcours" do
    run_controller <<~JS
      Object.assign(controller, {
        hasDetailsTarget: true, detailsTarget: { hidden: true }, hasPlaceIdTarget: true, placeIdTarget: { value: "" },
        hasNameTarget: true, nameTarget: { value: "" }, hasLatitudeTarget: true, hasLongitudeTarget: true, hasAddressTarget: true, hasFieldTarget: true,
        hasKnownTarget: true, knownTarget: { hidden: true }, knownNameTarget: {}, knownAddressTarget: {}, knownLinkTarget: {},
        lookupValue: "/restaurants/place", chosenValue: "Choisi"
      })
      const requests = []
      let asked
      onTimer = () => {
        window.google = { maps: { places: {
          SearchNearbyRankPreference: { DISTANCE: "DISTANCE" },
          Place: { searchNearby: async (request) => { asked = request; return { places: [ place ] } } }
        } } }
      }
      const place = { id: "ChIJ-pres", displayName: "Chez Léa", formattedAddress: "2 rue, 69002 Lyon, France", location: { lat: () => 45.759, lng: () => 4.832 } }
      globalThis.fetch = async (url, options) => { requests.push([ url, options ]); return { ok: false } }

      if (appended.length) throw new Error("chargé avant le clic")
      const places = await controller.searchNearby({ latitude: 45.757849, longitude: 4.8320449, accuracy: 10 }, 250)
      if (appended.length !== 1 || appended[0].src !== "https://google.test/script") throw new Error("script")
      if (places.length !== 1 || places[0] !== place) throw new Error("lieux")
      const expected = { fields: [ "id", "displayName", "formattedAddress", "location" ], locationRestriction: { center: { lat: 45.7578, lng: 4.832 }, radius: 250 },
        includedTypes: [ "restaurant" ], maxResultCount: 10, rankPreference: "DISTANCE" }
      if (JSON.stringify(asked) !== JSON.stringify(expected)) throw new Error(JSON.stringify(asked))

      await controller.choosePlace(place)
      if (controller.nameTarget.value !== "Chez Léa" || controller.addressTarget.value !== "2 rue, 69002 Lyon, France" || controller.fieldTarget.hidden) throw new Error("adresse")
      if (controller.placeIdTarget.value !== "ChIJ-pres" || controller.latitudeTarget.value !== 45.759 || controller.longitudeTarget.value !== 4.832) throw new Error("lieu")
      if (controller.detailsTarget.hidden || controller.statusTarget.textContent !== "Choisi") throw new Error("suite cachée")
      if (requests[0][0] !== "/restaurants/place" || requests[0][1].body.toString() !== "google_place_id=ChIJ-pres&latitude=45.759&longitude=4.832") throw new Error("doublon non cherché")

      window.google.maps.places.Place = {}
      if (await controller.searchNearby({ latitude: 1, longitude: 2 }, 250) !== null) throw new Error("sans recherche à proximité")
    JS
  end

  test "autour de moi : Google ne répond pas, null" do
    run_controller <<~JS
      onTimer = () => { if (timers === 2) appended[0].onerror() }
      if (await controller.searchNearby({ latitude: 1, longitude: 2 }, 250) !== null) throw new Error("pas null")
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
    assert_no_match(/google(?!_place_id)|gstatic|#{KEY}/, response.body)
    assert_no_match(/google|gstatic|ggpht|unsafe-inline|blob:/, response.headers["Content-Security-Policy"])
  end

  # Autorisé, mais pas chargé : la page n'a que l'adresse du script, dans un attribut.
  def assert_google_on_click
    url = css_select("form[data-controller~=places-autocomplete]").sole["data-places-autocomplete-script-value"]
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
        querySelector: (selector) => ({ "meta[name=csp-nonce]": { content: "nonce-de-la-page" }, "meta[name=csrf-token]": { content: "jeton-de-la-page" } })[selector] ?? null,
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
