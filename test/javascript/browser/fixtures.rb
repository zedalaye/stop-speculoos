# Génère les photos de test du navigateur (libvips, via ruby-vips). Usage :
#   bundle exec ruby test/javascript/browser/fixtures.rb DOSSIER
require "fileutils"
require "vips"

dir = ARGV.fetch(0)
FileUtils.mkdir_p(dir)

noise = ->(w, h, seed) { Vips::Image.gaussnoise(w, h, sigma: 30, mean: 128, seed: seed).cast(:uchar) }

# Photo de téléphone : 4032 × 3024 (12 Mpx), plus de 5 Mo, orientation EXIF 6 (à tourner de 90°).
# Moitié gauche (en mémoire) blanche et moitié droite noire, du bruit par-dessus pour peser lourd.
half = ->(w, h, value) { (Vips::Image.black(w, h, bands: 3) + value).cast(:uchar) }
base = half.(2016, 3024, 235).join(half.(2016, 3024, 20), :horizontal)
grain = noise.(4032, 3024, 1).bandjoin([ noise.(4032, 3024, 2), noise.(4032, 3024, 3) ]).copy(interpretation: :srgb)
photo = ((base * 0.9) + (grain * 0.1)).cast(:uchar).copy(interpretation: :srgb)
oriented = photo.mutate { |i| i.set_type!(GObject::GINT_TYPE, "orientation", 6) }
File.binwrite(File.join(dir, "telephone.jpg"), oriented.jpegsave_buffer(Q: 97, strip: false))

# Même chose, sans orientation, en Display P3 : un rouge vif doit rester rouge en sRGB.
red = ((Vips::Image.black(3000, 2000, bands: 3) + [ 240, 20, 20 ]) * 0.95 + noise.(3000, 2000, 4).bandjoin([ noise.(3000, 2000, 5), noise.(3000, 2000, 6) ]) * 0.05)
red = red.cast(:uchar).copy(interpretation: :srgb)
File.binwrite(File.join(dir, "p3.jpg"), red.icc_transform("p3", input_profile: "srgb").jpegsave_buffer(Q: 97, profile: "p3"))

# Petite photo (sous 1 Mo) : doit partir telle quelle.
File.binwrite(File.join(dir, "petite.jpg"), photo.thumbnail_image(800).jpegsave_buffer(Q: 80))

# Gros fichier illisible : la réduction échoue, l'original part.
File.binwrite(File.join(dir, "illisible.jpg"), "pas une image " * 200_000)

# PNG avec transparence, lourd.
alpha = noise.(2500, 2000, 7).bandjoin([ noise.(2500, 2000, 8), noise.(2500, 2000, 9), half.(2500, 2000, 0).extract_band(0) ])
File.binwrite(File.join(dir, "transparent.png"), alpha.copy(interpretation: :srgb).pngsave_buffer(compression: 1))

# Photo d'un capteur de 50 mégapixels (8192 × 6144), à tourner de 90° comme la photo de téléphone :
# moitié gauche (en mémoire) claire, moitié droite sombre.
big = half.(4096, 6144, 235).join(half.(4096, 6144, 20), :horizontal).copy(interpretation: :srgb)
big = big.mutate { |i| i.set_type!(GObject::GINT_TYPE, "orientation", 6) }
File.binwrite(File.join(dir, "capteur50.jpg"), big.jpegsave_buffer(Q: 90, strip: false))

# Plus de 65 mégapixels dans un fichier de moins de 1 Mo : réduit malgré sa légèreté.
File.binwrite(File.join(dir, "geante.jpg"), Vips::Image.black(13_001, 5000).jpegsave_buffer)

# JPEG progressif de plus de 25 mégapixels, dans moins de 1 Mo : même chose.
File.binwrite(File.join(dir, "progressive.jpg"), Vips::Image.black(6000, 5000).jpegsave_buffer(interlace: true))

# WebP de plus de 25 mégapixels : réduit lui aussi, sinon le serveur le refuserait.
File.binwrite(File.join(dir, "grand.webp"), (Vips::Image.black(6000, 5000, bands: 3) + 128).cast(:uchar).webpsave_buffer)
