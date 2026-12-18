# Essais des photos et de leur envoi dans un navigateur

`run.sh` ouvre `harness.html` (le vrai contrôleur Stimulus et `app/javascript/photos/`, avec le même
balisage que le formulaire de visite) dans Chromium ou Chrome sans interface, et lui fait choisir
des photos générées par `fixtures.rb` : photo de téléphone de 7 Mo à orientation EXIF, Display P3,
petite photo, fichier illisible, PNG transparent, 6 puis 5 photos, photo de 50 mégapixels (avec
des échecs simulés du canvas et de `createImageBitmap`, comme sur un téléphone), plus de 65
mégapixels dans moins de 1 Mo, grand WebP, champs appareil photo et galerie ensemble, envoi
pendant la réduction.

`upload.html` essaie l'envoi (`visit_upload_controller.js`) contre un faux serveur (`server.py`) :
progression, bouton bloqué, un seul envoi malgré plusieurs appuis, échecs, formulaire refusé.

```
test/javascript/browser/run.sh [chromium|google-chrome]
```

Il faut Node 22 ou plus (WebSocket intégré), libvips, `bundle install` et Python 3. Ce n'est pas lancé
par la CI (pas d'outillage de test système dans le dépôt) : à relancer à la main quand
`app/javascript/photos/`, `photo_input_controller.js` ou
`visit_upload_controller.js` change. Firefox et Safari ne sont pas pilotés.
