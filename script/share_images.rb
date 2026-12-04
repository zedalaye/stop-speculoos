#!/usr/bin/env ruby
# Les trois images d'aperçu des réseaux (1200 × 630, public/partage/) : générique, Stop, Love.
# Générées une fois et versionnées ; ce script sert à les refaire. Il dessine les mascottes
# de app/views/shared/_mascot.html.erb et la police Lilita One de vendor/assets/fonts, puis
# les photographie avec Chromium (en-tête, sans fenêtre). Aucun texte à traduire : le nom de
# l'application et ceux des équipes, qui ne changent pas d'une langue à l'autre.
#
#   ruby script/share_images.rb [dossier de sortie, public/partage par défaut]
#
# Les images sont servies avec un cache d'un an : en changer une, c'est aussi changer son nom
# (partage_image dans ApplicationHelper).
require "erb"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__)
OUT = File.expand_path(ARGV.fetch(0, File.join(ROOT, "public/partage")))
FONT = File.join(ROOT, "vendor/assets/fonts/lilita-one-latin.woff2")
NAME = "Un p’tit café ?"

def mascot(team)
  ERB.new(File.read(File.join(ROOT, "app/views/shared/_mascot.html.erb"))).result_with_hash(team: team)
end

# Repères des mascottes : 108 × 136, le speculoos est décalé à droite.
def figure(team, x, y, scale)
  offset = team == "stop" ? 0 : 9
  %(<g transform="translate(#{x} #{y}) scale(#{scale}) translate(#{offset} 0)">#{mascot(team)}</g>)
end

def page(body)
  <<~HTML
    <!doctype html><meta charset="utf-8">
    <style>
      @font-face { font-family: "Lilita One"; src: url("file://#{FONT}") format("woff2"); }
      html, body { margin: 0; width: 1200px; height: 630px; overflow: hidden; }
      text { font-family: "Lilita One", sans-serif; }
    </style>
    <svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630" viewBox="0 0 1200 630">
      <rect width="1200" height="630" fill="#bfe9ff"/>
      <rect y="540" width="1200" height="90" fill="#8fdc8a"/>
      <path d="M0 540h1200" stroke="#241b45" stroke-width="6"/>
      #{(0...12).map { |n| %(<circle cx="#{50 + n * 100}" cy="#{40 + (n.odd? ? 14 : 0)}" r="9" fill="#{%w[#ffd84d #ff6fa3 #2f57e6 #f5a63c][n % 4]}" stroke="#241b45" stroke-width="3"/>) }.join}
      #{body}
    </svg>
  HTML
end

def pill(x, y, width, label, fill, color)
  %(<rect x="#{x}" y="#{y}" width="#{width}" height="84" rx="22" fill="#{fill}" stroke="#241b45" stroke-width="6"/>
    <text x="#{x + width / 2}" y="#{y + 59}" font-size="52" text-anchor="middle" fill="#{color}">#{label}</text>)
end

generic = <<~SVG
  <text x="600" y="168" font-size="132" text-anchor="middle" fill="#241b45" stroke="#fff" stroke-width="14" paint-order="stroke" stroke-linejoin="round">#{NAME}</text>
  #{figure("stop", 245, 192, 2.0)}
  #{figure("love", 740, 192, 2.0)}
  <circle cx="600" cy="335" r="78" fill="#ffd84d" stroke="#241b45" stroke-width="8"/>
  <text x="600" y="360" font-size="72" text-anchor="middle" fill="#241b45">VS</text>
  #{pill(150, 468, 340, "Stop Speculoos", "#2f57e6", "#fff")}
  #{pill(710, 468, 340, "Love Speculoos", "#f5a63c", "#241b45")}
SVG

def team_image(team)
  fill, color, label = team == "stop" ? [ "#2f57e6", "#fff", "Stop Speculoos" ] : [ "#f5a63c", "#241b45", "Love Speculoos" ]
  <<~SVG
    <circle cx="330" cy="320" r="215" fill="#fff" stroke="#241b45" stroke-width="8"/>
    #{figure(team, 330 - 54 * 2.3, 320 - 68 * 2.3, 2.3)}
    <rect x="610" y="120" width="520" height="300" rx="30" fill="#fff" stroke="#241b45" stroke-width="8"/>
    <text x="870" y="260" font-size="86" text-anchor="middle" fill="#241b45">Un p’tit</text>
    <text x="870" y="360" font-size="86" text-anchor="middle" fill="#241b45">café&#160;?</text>
    #{pill(585, 440, 570, label, fill, color)}
  SVG
end

images = { "apercu-generique-1.png" => generic, "apercu-stop-1.png" => team_image("stop"), "apercu-love-1.png" => team_image("love") }
FileUtils.mkdir_p(OUT)
Dir.mktmpdir("share-images", Dir.home) do |dir|
  images.each do |file, body|
    html = File.join(dir, "page.html")
    File.write(html, page(body))
    system("chromium", "--headless", "--no-sandbox", "--hide-scrollbars", "--allow-file-access-from-files", "--default-background-color=ffffffff",
           "--force-device-scale-factor=1", "--window-size=1200,630", "--virtual-time-budget=2000", "--screenshot=#{File.join(dir, file)}", "file://#{html}",
           out: File::NULL, err: File::NULL) || abort("Chromium a échoué pour #{file}")
    system("magick", File.join(dir, file), "-strip", "-colors", "64", "-define", "png:compression-level=9", File.join(OUT, file)) || abort("magick a échoué")
  end
end
puts Dir[File.join(OUT, "*.png")].map { |f| "#{f} #{File.size(f)} octets" }
