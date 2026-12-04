# Partage et aperçus des réseaux : adresses absolues, balises Open Graph et Twitter, liens
# simples. Rien n'est chargé chez un réseau social ; un lien ne s'ouvre qu'après un clic, sans
# paramètre de suivi.
module ShareHelper
  # Images 1200 × 630 de public/partage/, générées une fois par script/share_images.rb. Servies
  # avec un cache d'un an : changer une image, c'est changer son nom.
  IMAGES = {
    "generic" => "apercu-generique-1.png",
    "stop" => "apercu-stop-1.png",
    "love" => "apercu-love-1.png"
  }.freeze
  IMAGE_SIZE = { width: 1200, height: 630 }.freeze

  OG_LOCALES = { fr: "fr_FR", en: "en_US" }.freeze

  # Réseaux : nom (écrit pareil dans toutes les langues), adresse d'ouverture. Texte et lien
  # sont encodés (%20, jamais « + »), rien d'autre dans l'adresse.
  NETWORKS = {
    "Facebook" => ->(text, url, _subject) { "https://www.facebook.com/sharer/sharer.php?u=#{enc(url)}" },
    "X" => ->(text, url, _subject) { "https://x.com/intent/post?text=#{enc(text)}&url=#{enc(url)}" },
    "WhatsApp" => ->(text, url, _subject) { "https://wa.me/?text=#{enc("#{text} #{url}")}" },
    "Bluesky" => ->(text, url, _subject) { "https://bsky.app/intent/compose?text=#{enc("#{text} #{url}")}" },
    "LinkedIn" => ->(text, url, _subject) { "https://www.linkedin.com/sharing/share-offsite/?url=#{enc(url)}" },
    :email => ->(text, url, subject) { "mailto:?subject=#{enc(subject)}&body=#{enc("#{text}\n\n#{url}")}" }
  }.freeze

  def self.enc(value)
    ERB::Util.url_encode(value)
  end

  # Origine du site : APP_HOST en production (seul domaine servi), sinon celle de la requête.
  def share_origin
    host = ENV["APP_HOST"].to_s.strip.presence
    host ? "https://#{host}" : request.base_url
  end

  # Adresse absolue d'une page ; l'accueil sans barre finale (https://k-fe.fr).
  def share_url(path = "/")
    path == "/" ? share_origin : "#{share_origin}#{path}"
  end

  def share_image_url(key)
    "#{share_origin}/partage/#{IMAGES.fetch(key)}"
  end

  # Texte à partager : les espaces insécables deviennent des espaces, qui s'encodent proprement.
  def share_text(text)
    text.tr("  ", "  ")
  end

  # [nom, adresse] des liens simples, dans l'ordre d'affichage.
  def share_links(text:, url:, subject:)
    NETWORKS.map do |network, href|
      [ network == :email ? t("share.email") : network, href.call(text, url, subject) ]
    end
  end

  # Balises du <head> : Open Graph, Twitter, adresse et langue. Chaque page donne titre,
  # description et image (content_for :title, :description, :share_image) ; sinon, ceux de l'app.
  def social_meta_tags
    title = content_for(:title) || t("app.name")
    description = content_for(:description) || t("app.description")
    image = content_for(:share_image) || "generic"
    alt = t("share.image_alt.#{image}", name: t("app.name"), stop: t("teams.names.stop"), love: t("teams.names.love"))
    tags = [
      [ "property", "og:type", "website" ],
      [ "property", "og:site_name", t("app.name") ],
      [ "property", "og:title", title ],
      [ "property", "og:description", description ],
      [ "property", "og:url", share_url(request.path) ],
      [ "property", "og:locale", OG_LOCALES.fetch(I18n.locale, "fr_FR") ],
      [ "property", "og:image", share_image_url(image) ],
      [ "property", "og:image:type", "image/png" ],
      [ "property", "og:image:width", IMAGE_SIZE[:width] ],
      [ "property", "og:image:height", IMAGE_SIZE[:height] ],
      [ "property", "og:image:alt", alt ],
      [ "name", "twitter:card", "summary_large_image" ],
      [ "name", "twitter:title", title ],
      [ "name", "twitter:description", description ],
      [ "name", "twitter:image", share_image_url(image) ],
      [ "name", "twitter:image:alt", alt ]
    ]
    safe_join(tags.map { |attribute, name, value| tag.meta(attribute.to_sym => name, content: value) }, "\n    ")
  end
end
