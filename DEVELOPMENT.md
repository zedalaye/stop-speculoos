# Un p’tit café ? - Documentation de Développement

## Vue d'ensemble du projet

« Un p’tit café ? » (accroche : « Pour ou contre le speculoos avec le café ? ») est le match du speculoos : il note la fin du repas au restaurant, avec deux équipes. Stop Speculoos veut être surprise, Love Speculoos veut son biscuit (valeurs techniques : `stop` et `love`). Le dépôt, la base et le module Rails gardent le nom StopSpeculoos. Le site permet aux utilisateurs de :

- Choisir une équipe (Stop Speculoos ou Love Speculoos) et noter le soin reçu dans un restaurant
- Visualiser une carte interactive des restaurants, avec l'équipe qui a l'avantage
- Lire les règles du match et le compte des points
- Partager des photos et commentaires de leurs visites

**Ton du projet:** Sérieux mais léger, aucun militantisme agressif. Focus sur la qualité de la boisson chaude de fin de repas et du soin reçu.

## Stack Technique

### Backend
- **Rails:** 8.1.4.1
- **Ruby:** 4.0.10 (via mise)
- **Base de données:** PostgreSQL (via Docker, port 5432)
- **Authentification:** Maison avec `has_secure_password` et `generate_token_for`
- **Emails:** Resend via SMTP (production), letter_opener_web (développement)
- **Storage:** ActiveStorage (disque en dev et en test, S3 en production)
- **Cache:** SolidCache (Rails 8)
- **Jobs:** SolidQueue (Rails 8)

### Frontend
- **CSS:** Tailwind CSS v4
- **JavaScript:** Importmap + Stimulus + Turbo
- **Carte interactive:** Leaflet.js
- **Autocomplete adresses:** Google Places API (nouvelle API avec web components)

### i18n
- **Langues:** Français (défaut) + Anglais
- **Détection auto:** Via header HTTP `Accept-Language`

## Architecture des Modèles

### User
```ruby
- email: string (unique, required)
- username: string (unique, 3-20 chars, choisi à l'activation ; lettres latines, accents acceptés, sans point ; noms réservés : Username::RESERVED)
- username_skeleton: string (unique ; refuse les pseudos ressemblants : sans accents ni séparateurs, 0 = o, 1 = i = l, m = rn, w = vv ; vide pour un ancien compte trop proche d'un autre)
- password_digest: string (nullable jusqu'à activation)
- activated_at: datetime
- admin: boolean (default: false, jamais attribuable par un formulaire)
- suspended_at: datetime (compte suspendu par un admin)
- team: string (stop ou love ; vide pour les comptes d'avant les équipes)
- team_chosen_at: datetime (dernier choix)
```

**Relations:**
- `has_many :visits`
- `has_many :reactions`
- `has_many :visited_restaurants` (through visits)

**Tokens:**
- `:activation` (expire 24h, invalidé après activation)
- `:password_reset` (expire 15min)

**Workflow d'activation:**
1. User s'inscrit avec son email (ni pseudo, ni mot de passe)
2. Email envoyé avec lien d'activation contenant un token
3. User clique sur le lien → formulaire pour choisir son pseudo, son mot de passe et son équipe
4. Soumission → compte activé (`activated_at` set) + connexion auto

**Âge :** le formulaire d'inscription a une case obligatoire « J'ai 15 ans ou plus »
(`User::MINIMUM_AGE`), vérifiée par `RegistrationsController`. Rien n'est enregistré, ni date
de naissance ni la case. Sans elle, ni e-mail ni plafond d'e-mails entamé ; la réponse ne
dépend toujours pas de l'adresse. Les limites de débit comptent la requête comme les autres.

**Équipe :** obligatoire à l'activation, puis modifiable sur « Mon compte » une fois par 30 jours
(`User#choose_team`, `TEAM_CHANGE_DELAY`), le premier choix comptant. Un compte sans équipe
la choisit avant sa prochaine visite.

**Confidentialité des comptes :** connexion, inscription et mot de passe oublié répondent
pareil que le compte existe ou non. L'inscription et le mot de passe oublié ne consultent
pas les comptes pendant la requête : `SignUpJob` et `PasswordResetJob` s'en chargent
(Solid Queue doit donc tourner). Leur argument est l'adresse chiffrée (`SealedEmail`). S'inscrire avec l'adresse d'un compte activé lui envoie
un e-mail `already_registered` ; avec celle d'un compte en attente, un nouveau lien.

**Comptes jamais activés :** supprimés chaque nuit après 30 jours sans nouvelle demande
d'inscription (`PurgeUnactivatedAccountsJob`), sauf s'ils ont du contenu.

**Limitation de débit** (`rate_limit`, réponse 429) :

| Action | Par réseau | Par adresse e-mail et réseau | Par adresse e-mail, tous réseaux |
|---|---|---|---|
| Connexion | oui | oui | par heure et par jour, bien plus haut |
| Inscription | oui | – | oui |
| Mot de passe oublié | oui | oui | sur la durée d'un lien, plus haut |
| Activation, nouveau mot de passe | oui | – | – |

Mot de passe redemandé sur « Mon compte » : par compte, par heure et par jour, toutes actions
ensemble (`PasswordConfirmation`).

Les valeurs sont dans les contrôleurs. Les limites sont vérifiées dans cet ordre : une requête
refusée par l'une ne compte pas dans les suivantes, donc un seul réseau ne peut pas bloquer
un compte pour les autres. Un nouveau mot de passe remet à zéro les essais de connexion et ceux
de « Mon compte » (`clear_password_limits`).

Pour l'inscription et le mot de passe oublié, l'adresse est comptée sans son étiquette
« +… », et un réseau IPv6 est aussi compté par /48. En plus, `EmailBudget` borne les e-mails
de tout le site, par heure et par jour : une part pour l'inscription (refusée au-delà), une
autre, réservée, pour le mot de passe oublié (comptée à l'envoi). Un dépassement écrit une
ligne `[e-mails] ALERTE` dans les logs. Variables : voir `.env.example`. Un même réseau a au
plus une part des inscriptions du jour (`SIGN_UP_NETWORK_SHARE`, 40 %, soit 20 par défaut), et un
/48 IPv6 `SIGN_UP_SITE_SHARE` (50 %, soit 25) : ces parts suivent `SIGN_UP_EMAILS_PER_DAY`.

Ajout d'une visite, modification d'une visite, réactions : par compte. Une visite qui ajoute
son restaurant compte aussi dans la limite des restaurants (`name: "restaurant"`), comme l'ancienne
page d'ajout. Restaurant d'un lieu de Google (`/restaurants/place`) et recherche d'un restaurant
(`/visits/new?q=`, `name: "search"`) : par compte, du même ordre.
Signalement des photos : par réseau. Affichage : par réseau, par minute et sur plusieurs heures.

Un réseau est une adresse IPv4 ou un /64 IPv6 (un /48 avec une adresse e-mail, ou pour l'affichage
des photos sur plusieurs heures). Les compteurs sont dans `Rails.cache` :
Solid Cache en production, en base et donc partagé entre processus. L'adresse du client
vient de `X-Forwarded-For` : un proxy public devant l'application (CDN, répartiteur de
charge) doit être déclaré dans `config.action_dispatch.trusted_proxies`, sinon tout le
monde partage la même limite.

**Sessions :** renouvelées à la connexion et à la déconnexion. Chaque connexion est une
ligne de `user_sessions` (`UserSession`) ; le cookie n'en porte que le jeton. Elle est
supprimée à la déconnexion et au changement de mot de passe, et expire après 14 jours
sans utilisation ou 60 jours. Pour fermer toutes les connexions d'un compte :
`user.user_sessions.delete_all`. Après connexion, retour à la
page demandée si c'est une adresse locale.

**Mon compte** (`/account`) : équipe, mot de passe, connexions, suppression. Pages et actions
réservées au compte connecté, sans identifiant dans l'adresse.

- *Changer de mot de passe* demande l'actuel. Toutes les connexions sont supprimées, celle de ce
  navigateur comprise, puis elle est rouverte avec un nouveau jeton (`keep_only_this_session`) :
  on reste connecté, mais une copie du cookie ne vaut plus rien. Après un mot de passe oublié,
  rien n'est rouvert, on se reconnecte.
- *Fermer les autres connexions* fait de même, sans mot de passe.
- *Supprimer le compte* redemande le mot de passe (`User#delete_account`). Une transaction :
  compte, visites et leurs photos, réactions, connexions. Les restaurants ajoutés restent, quel
  que soit leur état, et les signalements de photos des autres aussi, sans auteur ; ceux de ses
  propres photos partent avec elles. Les fichiers sont supprimés ensuite par `PurgePhotoJob`,
  qui réessaie si le stockage est en panne. Les notes sont calculées à l'affichage. Le dernier
  admin ne peut pas partir. Le journal de modération garde des identifiants, ni pseudo ni
  adresse ; seule la tâche `admin:delete_account` y ajoute une ligne. L'adresse et
  le pseudo redeviennent libres.
- *Verrous*, dans cet ordre partout : les admins (suspension, suppression d'un compte), le compte,
  ses connexions ou ses visites, les photos d'une visite, puis le restaurant d'une visite (validation
  d'une visite et de son restaurant nouveau). Plusieurs visites d'un compte se
  verrouillent de la plus récente à la plus ancienne (`created_at`, puis `id`), comme pour en
  remplacer (`Visit#replace_older_visits`, que la suppression d'un compte ne lance pas). Le mot
  de passe et la connexion courante sont revérifiés sous verrou ; une connexion fermée
  entre-temps renvoie à la page de connexion. Une requête en cours qui ne trouve plus le compte
  répond 404 (`RecordNotFound`), clé étrangère comprise.
- *Compte suspendu* : il ne se connecte plus, la page de connexion donne à tout le monde l'adresse
  contact@k-fe.fr (`ApplicationHelper::CONTACT_EMAIL`). Ne pas se fier à l'expéditeur d'une
  demande, qui s'imite : écrire soi-même à l'adresse du compte et attendre sa réponse. Puis, sur
  le serveur, `bin/rails "admin:delete_account[adresse@exemple.fr]"`, qui montre le compte et fait
  retaper l'adresse. L'adresse supprimée pourra se réinscrire.

### Restaurant
```ruby
- name: string (required)
- address: text (required)
- latitude: decimal(10,6)
- longitude: decimal(10,6)
- moderated: boolean (default: false)
- rejected_at: datetime (restaurant refusé, conservé mais non publié)
- user_id: auteur (facultatif : inconnu pour les restaurants d'avant cette colonne)
- google_place_id: string (identifiant du lieu chez Google, s'il vient de ses suggestions ; index unique partiel)
- region: string (déduite de l'adresse à chaque enregistrement ; vide si inconnue)
```

**Relations:**
- `has_many :visits`
- `has_many :reactions` (polymorphic)

**Ajout :** toujours avec une visite (`Visit#submit`), jamais seul. Nom, adresse, position et
identifiant du lieu viennent des suggestions de Google, dans le navigateur : position bornée,
identifiant fait de lettres, chiffres, `-` et `_` (255 au plus), région jamais reçue. L'ancienne
adresse `/restaurants/new` redirige (301) vers `/visits/new`.

**Lieu déjà dans l'app :** un même `google_place_id` n'est qu'à un restaurant ; un restaurant
refusé le libère (colonne vidée à l'enregistrement ; remis en attente, il ne le reprend pas). Le formulaire propose le restaurant connu
(`POST /restaurants/place`, avec la position dans le corps et le jeton du formulaire, JSON, 404 sinon ;
jamais de position dans une adresse) et l'enregistrement y ajoute la
visite (`joined_known_restaurant?`), publié ou en attente, s'il est à moins de
`Restaurant::DUPLICATE_DISTANCE` de la position reçue (`Restaurant#near?`). Un restaurant en attente
d'un autre compte reçoit aussi la visite (`Restaurant#choosable_by?` avec le lieu) : une tablée qui
ajoute le même lieu n'en fait qu'un restaurant. Il reste invisible (recherche, listes, carte, fiche),
sans rien dire de son auteur ; son nom et son adresse ne sont montrés qu'à son auteur et aux admins
avant validation (`Restaurant#readable_by?`, `restaurant_name`), et le formulaire affiche ceux de Google ; `POST /restaurants/place` le propose, et le retient dans la session
(`JoinableRestaurants`, effacée à la connexion et à la déconnexion) pour ouvrir son formulaire de
visite. Ailleurs (plus loin que `DUPLICATE_DISTANCE`), le nouveau restaurant est gardé sans
l'identifiant, et l'alerte de doublons des admins le montre (même nom, tout près). Même chose si
deux comptes ajoutent le lieu au même instant (`RecordNotUnique`). Les admins voient l'identifiant dans la
modération, avec un lien Google Maps (`google_maps_url`), sans appel au serveur de Google.

**Autour de soi** (« Je suis au restaurant », `NearbyRestaurants`, `nearby_controller.js`) : en tête de la page « Quel
restaurant ? », caché sans JavaScript (bouton et photo). Après un clic, le navigateur donne sa position
(`places/position.js` : haute précision, 15 s, 45 s au plus si la demande d'autorisation reste sans réponse). Refus,
délai, panne ou navigateur sans position : un message, la recherche par nom reste. La position part en
`POST /restaurants/nearby` (JSON, compte connecté), arrondie à 4 décimales (environ 11 m) dans le navigateur puis
au serveur, avec sa précision en mètres entiers si elle est connue, bornée à 99 999 m dans le navigateur (une
position très vague donne ainsi 422, jamais 400). Le serveur refuse (400, sans corps) une
coordonnée qui n'est pas un nombre décimal (au plus 3 chiffres avant la virgule, 10 après) ou qui sort du globe, une
précision qui n'est pas un nombre positif ; au-delà de `MAX_ACCURACY` (500 m, souvent un ordinateur situé par son
adresse IP), 422 avec `{"error": "imprecise"}` : la liste ne voudrait rien dire. Un 422 sans ce code vient du
jeton du formulaire refusé ; avec un 401 (session finie), un 403 ou une réponse qui n'est pas du JSON (renvoi vers la
connexion), le navigateur dit de recharger la page et montre le lien (la connexion ramène ensuite ici). Réponse : les restaurants que le compte peut choisir
(`choosable_by`, comme la recherche par nom) à moins de `RADIUS` (250 m), du plus proche au plus loin, `LIMIT` (10) au
plus : nom, adresse, distance arrondie aux 10 m (« à moins de 10 m » en dessous), en attente ou non, adresse du
formulaire de visite. Une requête bornée : la zone autour de la position (index `latitude, longitude`, comme la
carte), puis la distance approchée (plan local, exacte au mètre près à 250 m), triée et limitée par la base, la
position n'y entrant que par des paramètres liés (`NearbyRestaurants#squared_distance`, Arel) ; la
distance affichée est celle de `Restaurant#distance_to`. 20 demandes par 10 minutes et par compte, puis 429 sans corps.
**La position n'est jamais enregistrée** ni journalisée (POST, `latitude`, `longitude` et `accuracy` filtrés, clé de la
limite de débit faite du seul numéro de compte). Une liste plutôt qu'un choix automatique : en salle, la position est
juste à 10 ou 50 m près, parfois moins bien.

- **Photo** : « Retrouver le restaurant avec la position d'une photo » (le bouton vaut accord) lit la position GPS de
  l'EXIF dans le navigateur (`photos/exif.js`), sur le fichier d'origine, donc avant toute réduction (qui retire
  l'EXIF) : JPEG seulement (PNG, WebP : « pas de position »), 256 Ko lus au plus, segments, entrées et décalages
  bornés, 0,0 refusé, précision (`GPSHPositioningError`) envoyée si elle est là. Le champ n'a pas de nom et n'est
  dans aucun formulaire : le fichier n'est pas envoyé pour la recherche, et le champ est vidé après lecture. Puis même
  liste. Si le restaurant est ensuite choisi chez Google, sur la même page, la photo est reprise dans le champ
  « galerie » de la visite (s'il est vide), sans sa position : copie dont les valeurs GPS sont remises à zéro et le XMP
  retiré, orientation et image intactes (`withoutGps`), via `DataTransfer` ; le contrôleur des photos la réduit
  ensuite comme les autres. Un restaurant de l'app mène à une autre page : un fichier choisi ne survit pas à la
  navigation, sauf à le garder dans le navigateur (IndexedDB), avec sa position, ce qu'on ne fait pas ; la personne
  la choisit alors dans le formulaire. Les téléphones retirent souvent la position des
  photos partagées à un navigateur (sélecteur de photos d'Android, iOS selon les réglages) : le message le dit.
- **Google** : après la liste, « Chercher autour de moi chez Google », seulement avec une clé, seulement après ce
  clic : Places (New) `Place.searchNearby`, type `restaurant`, même rayon, 10 au plus, par distance, champs `id`,
  `displayName`, `formattedAddress`, `location` (SKU « Nearby Search Pro » : 5 000 appels gratuits par mois, puis
  32 $ les 1 000, d'après la grille de Google en décembre 2026, à revérifier). Un seul appel par position (même
  position arrondie, même liste : le bouton reste désactivé ; désactivé aussi pendant l'appel, le focus passant sur
  la liste) ; position arrondie à 4 décimales, comme pour l'application. Même script que « Chercher une
  adresse » (`places_autocomplete_controller.js`, outlet). Le lieu choisi remplit le formulaire du restaurant
  nouveau (`choosePlace`, comme une suggestion) : identifiant, contrôle de distance et doublons comme avant.

**Région** (`Region`) : clé stable (`auvergne-rhone-alpes`, `corse`, `la-reunion`…), noms dans
`regions.*`. Tirée du code postal de la dernière partie de l'adresse avant le pays (« 69001 Lyon,
France ») : département (deux chiffres, trois outre-mer), puis sa région, d'après une table dans le
code, sans service extérieur. Le pays est reconnu dans les langues courantes des suggestions de
Google ; une adresse sans pays, comme les plus anciennes, est lue comme française. Inconnue : pas de
code postal, autre pays, Monaco, collectivités d'outre-mer (codes 975, 986 à 988, Saint-Barthélemy
et Saint-Martin). Quelques communes ont le code postal d'un département voisin : leur région peut
être celle du voisin. Montrée aux seuls admins pour l'instant ; servira aux filtres.

**Recherche** (`Restaurant.search`, avant une visite ; `Restaurant.matching` et `Restaurant.best_first` pour la page
Restaurants ; logique dans `RestaurantQuery`) : nom ou adresse (donc la ville), sans accents ni casse, mots de
2 lettres ou chiffres au moins (6 mots et 100 caractères au plus), par pages de 10 (20 pages au plus), une requête
bornée. Parmi les restaurants publiés et ceux en attente du compte (`choosable_by`), jamais un restaurant refusé ni
celui d'un autre en attente, admin compris. Quatre niveaux, un résultat est classé selon le meilleur :
0. tous les mots présents tels quels dans le nom ou l'adresse (le comportement d'origine) ;
1. nom compacté égal au texte compacté ; 2. nom compacté contenant le texte compacté ;
3. nom compacté proche du texte compacté par trigrammes (`pg_trgm`), similarité d'au moins `RestaurantQuery::SIMILARITY`
(0,35), du plus proche au moins proche. À rang égal, par nom.

« Compacté » : sans accents, casse, espaces, tirets ni apostrophes, lettres doublées ramenées à une (« Mamma Mia »,
« mama mia » et « mammamia » donnent « mamamia » ; « L'Atelier » donne « latelier » ; « pizeria » trouve « Pizzeria »).
Le nom compacté est la colonne `restaurants.compact_name`, **calculée par PostgreSQL** (`GENERATED ALWAYS … STORED`) :
jamais écrite par l'application, toujours à jour, y compris par l'ancienne version qui tourne pendant un déploiement.
Une requête ne compacte que le texte cherché, avec la même expression (`RestaurantQuery.compact_sql`, vérifiée par un
test contre la colonne). Les niveaux 1 à 3 ne portent que sur le nom ; la ville n'y compte que comme mots en plus du texte : « mamma mia lyon »
trouve par le niveau 0, « mama mia lyon » encore par trigrammes (0,50), mais une ville longue ou plusieurs mots en
plus diluent la ressemblance (« mama mia lyonnais » : 0,38, de justesse).

Seuil 0,35 (similarité de `pg_trgm`, de 0 à 1), mesuré : de vraies fautes valent 0,40 ou plus (« mama mya » → Mamma Mia
0,40 ; « mamma mija » 0,50 ; « comptoire » → Le Comptoir 0,40 ; « chez pol » → Chez Paul 0,42 ; « pizaria » → Pizzeria
0,45 ; « bouchon lionais » → Le Bouchon Lyonnais 0,45), des noms sans rapport 0,33 ou moins (« mama mya » → Mamma Rosa ;
« pizaria » → Pizza Hut ; « le cèdre » → Le Cercle 0,31). Le nom entier compte : une faute dans un nom long dilue la
ressemblance. Une autre ville que celle du restaurant ne l'empêche plus d'être trouvé si le nom est proche
(« Le Petit Café, Paris » → Le Petit Café de Lyon, après ceux qui ont tous les mots).

**`pg_trgm` est facultatif.** La migration `AddCompactNameToRestaurants` fait `CREATE EXTENSION IF NOT EXISTS pg_trgm`
(extension « de confiance » depuis PostgreSQL 13 : le propriétaire de la base la crée sans être superutilisateur ;
vérifié avec un rôle ordinaire, propriétaire de sa base) et l'index trigramme GIN sur `compact_name`. Si l'extension
manque ou si le rôle n'a pas le droit, la migration continue : colonne seule, pas d'index, et `Restaurant.trigram?`
(lu une fois par processus) désactive le niveau 3, avec un avertissement dans les journaux. Pour la rattraper plus
tard : `CREATE EXTENSION pg_trgm;` en superutilisateur (ou via le rôle propriétaire), puis
`CREATE INDEX index_restaurants_on_compact_name_trigram ON restaurants USING gin (compact_name gin_trgm_ops);`
et redémarrer l'application. Le schéma (`db/schema.rb`) porte `enable_extension "pg_trgm"` : une base neuve
(développement, CI) a besoin des modules contrib de PostgreSQL (l'image `postgres:19.0-alpine` les contient).
L'ajout de la colonne calculée réécrit la table (quelques milliers de lignes) et la verrouille un instant.

Coût : le niveau 0 compare toujours le texte du nom et de l'adresse ligne à ligne, sans index (`translate`, `lower`) :
environ 60 ms pour 3 000 restaurants, 190 ms pour 10 000 (mesuré en base locale, une requête). Les niveaux 1 à 3 y
ajoutent peu (colonne stockée). Au-delà de quelques dizaines de milliers de restaurants, une colonne calculée du texte
nom + adresse avec le même index trigramme rendrait aussi le niveau 0 indexable.

**Méthodes clés:**
- `Visit.latest_biscuits(ids)` : le dernier biscuit vu de chaque restaurant ; `RestaurantReview.for(restaurant)` :
  l'avis moyen de la fiche (voir Points)

### Visit
```ruby
- user_id: references (vide : visite sans compte)
- restaurant_id: references
- team: string (équipe de l'auteur à la création, jamais modifiée ; choisie dans le formulaire sans compte ;
  vide pour les anciennes visites. Contrainte : une visite sans compte a une équipe)
- visited_on: date (jour de Paris de la création, jamais modifié ; défaut calculé par PostgreSQL)
- accompaniment: string (speculoos, other ou nothing)
- accompaniment_rating: integer (ancienne question, plus demandée ; montrée aux admins si elle existe)
- enthusiasm, atmosphere, welcome, attentiveness, ending: integer (voir answer_scale ; vide : « Je préfère ne pas me prononcer »)
- answer_scale: integer (2 : 0 à 2, par rapport à ce qu'on attendait ; 1 : l'ancienne échelle, 0 à 3, gardée
  telle quelle et hors de l'avis moyen ; défaut 1 en base pour l'ancienne version pendant un déploiement)
- comment: text (max 1000 chars)
- moderated: boolean (default: false)
- rejected_at: datetime (visite refusée, conservée mais non publiée)
- replaced: boolean (une visite plus récente de la même personne dans le même restaurant a été validée : hors de l'avis moyen, mais rapporte toujours ses points)
- resubmissions: integer (renvois en modération après un refus, depuis la dernière validation)
- revised_after_approval_at: datetime (dernière modification depuis la validation, effacée à la décision suivante)
```

**États:** en attente (`moderated: false`, sans `rejected_at`), validée
(`approve!`), refusée (`reject!`). La file de modération et la page de la visite montrent aux
admins, et à eux seuls, les réponses, la note et si la visite a été modifiée après validation.

**Relations:**
- `belongs_to :user, optional: true`
- `belongs_to :restaurant`
- `has_many :reactions` (polymorphic)
- `has_many_attached :photos` (1 à 5 par visite, 100 par compte ; une seule sans compte)

**Réponses :** facultatives. Vérifiées sur la nouvelle échelle seulement. Modifier une réponse
d'une visite de l'ancienne échelle (`forget_old_answers`, aussi à l'ouverture du formulaire)
efface les anciennes et passe à la nouvelle.

**Une visite par jour :** une seule par compte, restaurant et jour de Paris (`visited_on`) :
validation sous le verrou du compte, et index unique partiel en base (les visites sans compte
n'y sont pas). Une collision en base devient la même erreur (`already_today`). Le formulaire
le dit dès l'ouverture, avec un lien vers la visite du jour.

**Sans compte :** pas d'auteur, l'équipe choisie dans le formulaire, une photo, la case de
cession (`rights_waived`, attribut non stocké, vérifié à la création) ; seulement dans un
restaurant publié. Une seule file pour tous les visiteurs sans compte
(`Visit::MAX_PENDING_GUESTS`), sous un verrou consultatif PostgreSQL (`with_guest_lock`), et
une part bornée par réseau et par site IPv6 (`MAX_PENDING_GUESTS_PER_NETWORK`, `…_PER_SITE`) :
la visite garde les empreintes HMAC de `GuestLimits` (`guest_network`, `guest_site`) jusqu'à
sa modération, puis elles sont effacées. Les limites par connexion sont dans `GuestLimits`
(voir Routes). Personne ne voit les boutons de l'auteur sur une visite sans compte, et sa photo
se signale comme les autres. Refusée, elle est supprimée avec sa photo après
`Visit::REJECTED_GUEST_RETENTION` (`PurgeRejectedGuestVisitsJob`, chaque jour).

**Photo obligatoire :** une au moins à la création et après chaque modification, vérifiée par
`submit` et `revise` (une ancienne visite sans photo en demande donc une pour être modifiée).
Une photo retirée par un admin laisse la visite publiée, hors des notes tant que l'auteur n'en
a pas ajouté une autre, validée. C'est l'admin qui juge si la photo montre bien la boisson.

**Photos :** JPEG, PNG ou WebP reçus par le formulaire (pas d'envoi direct), 15 Mo chacune, 65 mégapixels
pour un JPEG (réduit par libjpeg à la lecture), 25 pour un JPEG progressif, un PNG ou un WebP
(décodés en entier, 500 Mo à 50 mégapixels). Deux champs sous le même nom : l'appareil photo (`capture`, téléphones et
tablettes seulement) et la galerie. Le navigateur réduit d'abord chaque photo à 2048 pixels (JPEG,
qualité 0,8, `app/javascript/photos/`), de trois façons essayées l'une après l'autre (canvas,
`createImageBitmap`, canvas sans processeur graphique) ; toute photo au-delà de la limite de
pixels est réduite, même légère. Si la réduction échoue, le fichier d'origine part quand le serveur
peut l'accepter ; sinon la personne voit pourquoi avant l'envoi (dimensions lues dans l'en-tête du
fichier). Sans JavaScript, le fichier d'origine part et le serveur juge. Un formulaire refusé est
journalisé (`[visites] formulaire refusé : photos:too_many_pixels`, champ et clé seulement), et une
photo refusée aussi (`[photos] refusée : too_many_pixels (jpeg, 8192×6144, 6.2 Mo)`), sans nom de
fichier.

**Envoi :** `visit_upload_controller.js` envoie le formulaire de visite en `XMLHttpRequest` (seule
façon de suivre la progression), affiche le pourcentage et ignore tout nouvel appui jusqu'à la
réponse. `VisitUploads` remplace alors la redirection par un 201 avec `X-Upload-Location` : le
navigateur ne la suit pas, et le message de confirmation reste pour la page d'arrivée. Un
formulaire refusé (422, 429) remplace la page sans la recharger. Trop de photos en attente (503) :
la page reste telle quelle, photos choisies comprises, avec un message. Coupure, erreur du serveur ou
2 minutes sans avancer : message, et le bouton redevient utilisable. Sans JavaScript, envoi
classique.

- `Visit::PhotoFile` décode chaque fichier avec libvips, sans se fier au type annoncé, et le
  réencode en WebP : orientation appliquée, sRGB, 2048 pixels au plus, aucune métadonnée
  (EXIF, position GPS, XMP). **Le fichier reçu n'est jamais conservé**, son nom non plus.
- `Visit::PhotoBatch` stocke l'image et ses variantes avant l'enregistrement de la visite,
  hors transaction. `Visit` n'accepte que ces images.
- HEIC (iPhone) : refusé avec la marche à suivre. Safari convertit en JPEG les photos
  choisies dans la photothèque, car le champ n'annonce que JPEG, PNG et WebP.
- Sans libvips (paquet `libvips42t64`, ou `libvips42` avant Ubuntu 24.04), toute photo,
  donc toute nouvelle visite, est refusée et le reste de l'application fonctionne ; en local, les tests concernés sont
  passés (`skip`), en CI ils échouent.

**Copies exactes :** une photo ajoutée est refusée si c'est la copie d'une photo d'une autre
visite du même compte, validée ou en attente, ou d'une autre photo de la visite. Celles de ses
visites refusées ne comptent pas : il peut renvoyer sa photo dans le bon restaurant. Les photos déjà
en place ne sont pas vérifiées. Si elle est dans la visite d'un autre compte, elle est acceptée et
la file de modération le signale aux admins seulement (`Visit.sharing_photos`). L'empreinte est la
somme de contrôle de l'image réencodée (`active_storage_blobs.checksum`) : mêmes pixels, quels que
soient le nom et les métadonnées du fichier reçu. Le réencodage d'un fichier donne toujours les
mêmes octets avec les mêmes versions de libvips et de ses bibliothèques ; après une mise à jour,
une copie d'une photo plus ancienne peut ne plus être reconnue.

**Affichage :** `GET /visits/:visit_id/photos/:id/(thumb|medium)` (`VisitPhotosController`),
pour qui peut voir la visite (`Visit.visible_to`). Seules les variantes sont servies :
`:thumb` (400 pixels) et `:medium` (1200), en WebP. Visite publiée : cache public de cinq
minutes ; sinon, privé et revérifié à chaque fois. Un navigateur qui a déjà la photo reçoit
un 304, sans lecture sur S3. Stockage injoignable ou en panne : 503, après un seul essai aux
délais courts (service `amazon_display`) ; les envois gardent des délais plus longs.

**Suppression :** une photo retirée, ou dont la visite, le compte ou le restaurant est
supprimé, passe par `PurgePhotoJob`, qui supprime ses fichiers puis ses lignes et réessaie
en cas de panne. `PurgeOrphanPhotosJob` rattrape chaque jour ce qui n'a pas abouti.

**Signalement :** un bouton sur la page de la visite, avec ou sans compte, sans motif
(`PhotoReport`, un par photo). Les admins gardent ou retirent la photo sur `/admin/photos` ;
ils peuvent aussi retirer toute photo depuis la page de la visite. Le retrait est immédiat,
au cache de cinq minutes près. `PhotoReportsAlertJob` prévient les admins par e-mail, une fois
par heure au plus, et le menu leur montre combien de contenus attendent une décision.

**Méthodes clés:**
- `visible_to(user)`: visites validées, plus les siennes ; tout pour un admin
- `submit(new_photos:)`: enregistre une nouvelle visite avec ses photos, et son restaurant s'il est
  nouveau : les deux, le compte verrouillé, dans une transaction, ou rien (photos stockées avant,
  supprimées en cas d'échec, comme toujours). La visite et son restaurant prennent alors deux places
  dans la file (`pending_slots`)
- `with_new_restaurant?`: restaurant en attente, proposé par l'auteur de la visite
- `points` : les points de la visite si elle est acceptée, sans la bienvenue (affichés aux admins)
- `revise(attributes, new_photos:, removed_photo_ids:)`: modification par l'auteur, garde les autres photos et renvoie la visite en modération si elle change

### Points (`Scoring`, `Scoreboard`, `RestaurantReview`)
- **Réglages** : le barème est dans une seule constante, `Scoring::POINTS` (visite, biscuit selon
  l'équipe, bonus et leurs seuils, bienvenue, visite sans compte) ; questions et réponses aussi
  dans `app/models/scoring.rb`.
- **Page des règles** (`/regles`) : elle lit ces réglages, `GuestLimits` et `User::TEAM_CHANGE_DELAY`.
  Aucun chiffre dans les clés `rules.*`, `grand_match.*`, `visits.guest.*` ni `visits.review.*`,
  vérifié par `test/controllers/pages_controller_test.rb`.
- **Points d'une visite acceptée** (`Scoring.visit_points`) : la visite, plus le biscuit selon
  l'équipe (il peut être négatif), plus un bonus si au moins `answers_min` réponses (hors « Je
  préfère ne pas me prononcer », toutes échelles), plus un bonus pour un avis écrit assez long
  (en caractères). Sans compte : `guest_visit` seulement.
- **Bienvenue** : une fois par compte, à l'équipe de sa première visite acceptée (date de
  création). Elle disparaît si cette visite ne compte plus et qu'il n'en reste aucune ; sinon elle
  passe à la suivante.
- **Visites qui rapportent** (`Visit.earning`) : validées, avec une équipe, un jour, au moins une
  photo, dans un restaurant publié. Une visite remplacée rapporte toujours : chaque jour compte.
  Refusée, supprimée ou sans photo : plus rien.
- **Rien n'est stocké** : `Scoreboard` recalcule les totaux depuis les visites, en deux requêtes
  (visites groupées par équipe, compte, biscuit, nombre de réponses et longueur de l'avis bornés ;
  premières visites pour la bienvenue). Changer le barème change tout l'historique. Un total peut
  être négatif. Seuls les totaux du grand match restent une minute en cache, oubliés à chaque
  décision d'admin (`Scoreboard.forget_global`).
- **Grand match** (en tête de l'accueil) : `Scoreboard.global`, les totaux, l'équipe en tête et
  son avance, et les points des 7 derniers jours (`TREND_PERIOD`). Aucun restaurant ni pseudo.
  La corde (`restaurants/_scene`) glisse selon la part de l'écart dans les points.
  `Scoreboard.for_user(user)` : les points d'une personne, sur « Mon compte ».
- **Fiche d'un restaurant** : le dernier biscuit vu (`Visit.latest_biscuits`, toutes visites qui
  rapportent, avec ou sans compte) et l'avis moyen (`RestaurantReview`) : pour chaque question,
  la réponse la plus proche de la moyenne, sur la dernière visite de chaque personne avec un
  compte, nouvelle échelle seulement. Une requête chacun. Pas de jauge par restaurant.
- La liste et la carte donnent le dernier biscuit seul (`MatchesHelper#biscuit_summary`). Le JSON
  n'a ni pseudo, ni réponse individuelle.

### Reaction
```ruby
- reactable_type: string (polymorphic)
- reactable_id: bigint (polymorphic)
- user_id: references
- emoji: string (👍 ❤️ 😄 😮 😢)
```

**Contraintes:**
- Un user ne peut réagir qu'une fois par item (unique index)
- `Reaction.set` ajoute ou remplace en une instruction (`upsert`) ; recliquer sur son emoji le retire

**Règles:** comptes connectés, éléments publiés seulement, pas à sa propre visite. Compteurs
seulement (`Reaction::Tally`), on n'affiche pas qui a réagi. Un élément qui repasse en
modération garde ses réactions, masquées. Celles d'un élément effacé sans callbacks sont
purgées chaque jour (`Reaction.orphaned`).

## Routes Principales

### Pages d'équipe
- `GET /equipes/:team` (`stop` ou `love`) → TeamPages#show, publique ; `GET /sign_up?team=` propose l'équipe à l'activation

### Authentification
- `GET /sign_in` → Sessions#new
- `POST /sign_in` → Sessions#create
- `DELETE /sign_out` → Sessions#destroy
- `GET /sign_up` → Registrations#new
- `POST /sign_up` → Registrations#create
- `GET /activate` → Activations#edit (jeton dans le fragment de l'adresse, jamais envoyé au serveur)
- `PATCH /activate` → Activations#update
- `GET /password_resets/new` → PasswordResets#new
- `POST /password_resets` → PasswordResets#create
- `GET /new_password` → PasswordResets#edit
- `PATCH /new_password` → PasswordResets#update

### Application (à créer)
- `GET /account` → Accounts#show (« Mon compte ») ; `/team`, l'ancienne adresse de « Mon équipe », y redirige (301)
- `PATCH /team` → Teams#update
- `PATCH /account/password` → Accounts::Passwords#update
- `DELETE /account/other_sessions` → Accounts::OtherSessions#destroy
- `GET /account/deletion/new`, `DELETE /account/deletion` → Accounts::Deletions#new, destroy
- `GET /` → Home#index : présentation, grand match, galerie (voir « Galerie de l'accueil »)
- `GET /restaurants` → Restaurants#index : la page « Restaurants » (recherche, filtres, liste paginée, carte ;
  voir « Page Restaurants »). `GET /restaurants.json?south=…&west=…&north=…&east=…` : le JSON de la carte pour
  une zone, 400 sans zone valide
- `GET /restaurants/:id` → Restaurants#show (dernier biscuit vu, avis moyen et visites validées)
- `resources :restaurants` : index, show (ni ajout seul, ni modification, ni suppression par le web), avec nested visits et reaction
- `GET /restaurants/new` → 301 vers `/visits/new`
- `POST /restaurants/place` (`google_place_id`, `latitude`, `longitude` dans le corps) → Restaurants#place (JSON : le restaurant de ce lieu, s'il est dans l'app, publié ou en attente, à cette position ; sinon 404 ; sans connexion, 401)
- `POST /restaurants/nearby` (`latitude`, `longitude`, `accuracy`) → Restaurants#nearby (JSON : « Je suis au restaurant » ; sans connexion, 401)
- `GET /visits/new` → Visits#new sans restaurant : « Quel restaurant ? » (recherche `q`, `page`), puis « Pas dans la liste ? » et le formulaire d'un restaurant nouveau avec la visite (sans compte : la recherche seule)
- `POST /visits` → Visits#create : restaurant nouveau (`restaurant[…]`) et visite (`visit[…]`) ensemble (compte obligatoire)
- `GET|POST /restaurants/:id/visits…` → Visits#new, create, restaurant déjà choisi (depuis sa fiche ou la recherche) (comptes connectés, 10 créations par heure et par personne). Sans compte, dans un restaurant publié : la visite sans compte, avec les limites de `GuestLimits` par connexion (envois par heure, visites par heure, une par restaurant et par jour), et plus larges par site IPv6 (/48), dont les clés de cache sont une empreinte HMAC du réseau, jamais l'adresse
- `GET /visits/merci` → Visits#thanks : après une visite sans compte, l'invitation à s'inscrire
- `GET /visits` → Visits#index (« mes visites »)
- `GET /visits/:id` → Visits#show (visite validée, ou la sienne, ou admin)
- `/visits/:id` → Visits#edit, update, destroy (auteur seulement, sinon 404)
- `GET /admin/visits` → Admin::Visits#index (file de modération, admins seulement)
- `PATCH /admin/visits/:id/approve`, `/reject` et `/restore` (refus annulé) → décision de l'admin
- `/admin/restaurants` : mêmes actions pour les restaurants
- `GET|PATCH /admin/visits/:id/move` → choix du restaurant d'arrivée, puis déplacement (`VisitMove`)
- `GET|PATCH /admin/restaurants/:id/merge` → fusion d'un doublon : ses visites vont dans l'autre restaurant, puis il est supprimé
- `GET /admin/rejected` → visites et restaurants refusés, à remettre en attente
- `PUT|DELETE /visits/:visit_id/reaction` et `/restaurants/:restaurant_id/reaction` → Reactions#update, destroy
- `POST /visits/:visit_id/photos/:id/report` → PhotoReports#create
- `/admin/photos` : photos signalées, `PATCH …/keep`, `DELETE` pour retirer
- `GET /regles` → Pages#rules ; `/manifesto`, l'ancienne adresse, y redirige (301)
- `GET /mentions-legales` → Pages#legal_notice ; `GET /donnees-personnelles` → Pages#privacy
- Les pages de `PagesController` s'ouvrent aussi avec un ancien navigateur ; les autres le
  refusent (`allow_browser`, 406)

## Configuration Requise

### Variables d'environnement (.env)
```bash
# Pas nécessaire en développement (letter_opener_web capture les e-mails) :
# RESEND_API_KEY, MAILER_FROM et APP_HOST ne servent qu'en production.

# Complétion d'adresse d'un restaurant nouveau, avec une visite (Google Places)
GOOGLE_MAPS_API_KEY=your_google_maps_api_key
```

### Emails

**En développement :**
Le projet utilise **letter_opener_web** pour prévisualiser les emails dans le navigateur :
- Les emails sont capturés et ne sont PAS envoyés réellement
- Accès à l'interface : `http://localhost:3000/letter_opener`
- Chaque email envoyé s'ouvre automatiquement dans un nouvel onglet
- Pas besoin de clé Resend

**En test :** livraison `:test` (les e-mails restent dans `ActionMailer::Base.deliveries`).

**En production :**
[Resend](https://resend.com/docs/send-with-rails-smtp) est utilisé via SMTP
(`smtp.resend.com:465`, TLS, utilisateur `resend`, mot de passe = clé API).
Le SMTP a été préféré à la gem `resend` : aucune dépendance de plus, et la
configuration reste celle d'Action Mailer.

Variables à définir dans Hatchbox :
- `RESEND_API_KEY` : clé API Resend (accès « Sending access » limité au domaine d'envoi)
- `MAILER_FROM` : expéditeur, sur le domaine vérifié dans Resend (ex. `Un p’tit café ? <bonjour@mail.exemple.fr>`)
- `APP_HOST` : domaine de l'application, pour les liens dans les e-mails

S'il en manque une, l'application démarre quand même (et `assets:precompile`
passe), un avertissement est écrit dans les logs, et chaque envoi échoue avec
`ApplicationMailer::DeliveryNotConfigured`, qui nomme les variables
manquantes (jamais leur valeur).

Configuration dans `config/environments/production.rb` et
`app/mailers/application_mailer.rb`.

**À faire une fois dans Resend :**
1. Ajouter le domaine d'envoi (Domains → Add domain), de préférence un
   sous-domaine dédié (ex. `mail.exemple.fr`). La région et le return-path ne
   se changent plus ensuite.
2. Créer chez l'hébergeur DNS les enregistrements que Resend affiche : SPF
   (TXT et MX du sous-domaine de retour) et DKIM (TXT `resend._domainkey`).
3. Ajouter un enregistrement DMARC s'il n'y en a pas (TXT `_dmarc`, par
   exemple `v=DMARC1; p=none;` pour commencer, puis durcir).
4. Attendre que Resend affiche le domaine « Verified ».
5. Créer une clé API « Sending access » limitée à ce domaine et la mettre dans
   `RESEND_API_KEY` sur Hatchbox, jamais dans le dépôt.

### Journaux et jobs
- Les saisies des formulaires sont filtrées des journaux
  (`config/initializers/filter_parameter_logging.rb`) ; les identifiants restent. La recherche d'un
  restaurant (`q`) et l'identifiant d'un lieu de Google (`google_place_id`) aussi, jusque dans
  l'adresse demandée (« Started GET »), ainsi que la position de « Je suis au restaurant » (`latitude`,
  `longitude`, `accuracy`, en POST). Tout nouveau
  champ s'ajoute au filtre et à `test/integration/form_logs_test.rb`.
- Jobs terminés effacés par une tâche de `config/recurring.yml` ; jobs en échec par
  `PurgeFailedJobsJob`, après `PurgeFailedJobsJob::RETENTION`. Pour en relancer un, le faire avant.

### Base de données PostgreSQL
Connexion Docker configurée dans `config/database.yml`:
```yaml
username: rails
password: devpassword
host: localhost
port: 5432
```

## État d'Avancement

### ✅ Complété

1. **Infrastructure de base**
   - Application Rails 8.1.2 initialisée
   - PostgreSQL configuré et connecté
   - Tailwind CSS v4 installé
   - Migrations créées et exécutées

2. **i18n**
   - Configuration FR/EN
   - Détection auto de la langue navigateur
   - Traductions complètes pour l'authentification

3. **Modèles**
   - User, Restaurant, Visit, Reaction créés
   - Relations définies
   - Validations en place
   - ActiveStorage configuré pour les photos

4. **Authentification complète**
   - Controllers: Sessions, Registrations, Activations, PasswordResets
   - Concern `Authentication` (current_user, require_authentication, etc.)
   - Vues Tailwind pour toutes les pages d'auth
   - Templates d'emails HTML + texte
   - Workflow d'activation par email fonctionnel

5. **UI de base**
   - Navigation responsive
   - Flash messages
   - Error messages partial
   - Layout application

6. **Restaurants & Carte**
   - Controller Restaurants (index, show, new, create)
   - Fiche d'un restaurant : notes des deux équipes, avantage et visites validées
   - Vue index avec carte interactive Leaflet.js
   - Avantage en texte dans la carte et la liste
   - API JSON pour chargement dynamique des restaurants
   - Restaurant ajouté avec une visite : recherche dans l'app d'abord, puis Google
   - Intégration Google Places API (nouvelle API avec `gmp-place-autocomplete`)
   - Autocomplete d'adresse avec remplissage automatique des coordonnées et de l'identifiant du
     lieu, après un clic. La position, obligatoire, ne vient que de là : sans Google ou sans
     JavaScript, un restaurant ne peut pas être ajouté, et la page le dit
   - Région déduite du code postal ; un lieu de Google déjà dans l'app est proposé
   - Stimulus controllers: `map`, `places-autocomplete`, `flash`
   - Traductions FR/EN pour les formulaires et validations

7. **Visites, photos et modération**
   - Controller Visits : plusieurs visites par personne et par restaurant
   - Publication après validation par un admin (`/admin/visits`)
   - Liste « mes visites », avec l'état de chacune
   - Au moins une photo par visite, sur S3 en production, signalement et retrait

8. **Équipes et notes**
   - Choix de l'équipe à l'activation, puis sur « Mon compte »
   - Formulaire de visite : accompagnement, 5 questions, photo obligatoire
   - Notes Stop et Love, avantage

9. **Réactions**
   - Cinq emojis sur les visites et les restaurants publiés, compteurs en Turbo Stream

### 🚧 À Faire

1. **Restaurants - Fonctionnalités avancées**
   - Actions edit et update pour modifier un restaurant

2. **Système de Visites**
   - Pagination des listes de visites

3. **Système de Modération**
   - API d'IA pour modération auto (OpenAI/Claude)

4. **Cache & Performance**
   - Fragment caching pour la carte
   - Optimisation des requêtes N+1

5. **Mobile & UX**
   - Tests responsive sur mobile
   - Touch-friendly pour la carte
   - PWA configuration (optionnel)

## Décisions Techniques Importantes

### Nom affiché et textes
- Le nom vient de la clé `app.name` (même valeur dans `fr.yml` et `en.yml`), l'accroche de
  `app.tagline` : ne pas les recopier ailleurs. Apostrophe typographique (’) et espace
  insécable avant le « ? ». `app.description` (la présentation, raccourcie) sert aux
  métadonnées de la page et du partage.
- Les noms des équipes viennent de `teams.names.*`, les mêmes en français et en anglais : les
  autres textes les reçoivent (`%{team}`, `%{stop}`, `%{love}`). « Stop Speculoos » ressemble
  à l'ancien nom du produit : `test/config/wording_test.rb` ne l'accepte que dans cette clé,
  écrit exactement ainsi.
- Le « ? » fait partie du nom : dans une phrase, mettre le nom entre guillemets, sans
  doubler la ponctuation ; dans un objet d'e-mail, le mettre en tête.
- En français, on tutoie le visiteur partout. Seule exception : « On est content de vous
  servir. », la maison qui parle à ses clients. `test/config/wording_test.rb` le vérifie,
  et refuse l'ancien nom du produit.

### Pourquoi authentification maison plutôt que Devise?
- Rails 8 fournit `generate_token_for` qui simplifie énormément
- Plus léger et adapté aux besoins précis du projet
- Workflow d'activation custom (email → définir password)

### Mentions légales et données personnelles
- Textes dans `legal.*`, validés : ne pas en ajouter ni les reformuler sans accord. Le pied de
  page (`shared/_footer`, dans la mise en page, donc pas dans les e-mails) mène aux deux pages et
  à `ApplicationHelper::CONTACT_EMAIL`, seule source de l'adresse.
- Le responsable est désigné par un pseudonyme, la clé `legal.privacy.controller_name` (même
  valeur dans les deux langues). Le nom de l'auteur du projet n'apparaît nulle part sur le site ;
  un test le lit dans `LICENSE` et le vérifie.
- Aucun chiffre dans `legal.privacy` : âge et durées sont lus dans `User`, `UserSession` et
  `ModerationAction`. Les durées réglées hors de l'application (journaux du serveur, sauvegardes
  de la base) sont dans `PagesHelper::HOSTING_RETENTION` : les changer là si le réglage change.
  La durée des messages reçus à l'adresse de contact est `PagesHelper::CONTACT_RETENTION`.
  À côté, `RATE_LIMIT_IP_RETENTION` reprend le `max_age` par défaut de Solid Cache, qui garde les
  adresses IP des limites d'essais (`config/cache.yml` ne le fixe pas).
- Le reste de ces pages décrit le code et l'hébergement. À relire quand on ajoute une donnée, un
  cookie, un prestataire ou un appel à un service extérieur depuis le navigateur.

### Affichage « kermesse »
- Couleurs, polices et composants (`.box`, `.btn`, `.adv`, `.choice`…) dans
  `app/assets/tailwind/application.css`. Une page adopte la direction avec
  `content_for :theme, "kermesse"` ; la modération et les pages qui ne le font pas restent
  sobres. La navigation, commune, l'a toujours.
- La couleur d'une équipe va toujours avec son icône (`shared/_icon`) et son libellé ; ni
  rouge ni vert pour dire une note. La tasse et le speculoos sont dans `shared/_mascot`.
- Sur l'accueil, `restaurants/_scene` (décorative, masquée aux lecteurs d'écran) : la corde
  glisse vers l'équipe en tête (`MatchesHelper#rope_pull`, proportionnel et plafonné),
  animée par le contrôleur `rope` sauf si les animations sont réduites.
- Contrastes AA : texte encre `#241b45` sur les fonds clairs, orange et rose ; blanc sur le
  bleu Stop `#2f57e6`. Ne pas mettre de blanc sur l'orange ou le rose.

### Polices hébergées ici
`vendor/assets/fonts/` : Lilita One et Nunito (variable), sous SIL OFL 1.1, textes de
licence joints. Fichiers latin et latin étendu repris des paquets npm
`@fontsource/lilita-one` et `@fontsource-variable/nunito` 5.3.0, dont l'empreinte a été
vérifiée. Aucun appel à un service externe de polices.

### Leaflet hébergé ici
`vendor/javascript/leaflet.js` et `vendor/assets/leaflet/` (licence BSD-2-Clause jointe)
viennent du paquet npm `leaflet` 1.9.4 (`dist/leaflet-src.esm.js`, `leaflet.css`,
`images/`), dont l'empreinte a été vérifiée. Pour changer de version : remplacer les
fichiers, le numéro dans `config/importmap.rb` et les empreintes de
`test/integration/content_security_policy_test.rb`.

### Pourquoi Leaflet.js plutôt que Google Maps?
- Open source et gratuit
- Léger et performant
- Google Maps API sera utilisé uniquement pour autocomplete/geocoding

### Structure de modération
- `moderated: false` par défaut sur Restaurant et Visit (concern `Moderatable`)
- Seuls les contenus modérés apparaissent publiquement ; l'auteur et les admins voient aussi les autres
- Une visite n'est publique que si son restaurant l'est ; on n'ajoute de visite qu'à un restaurant qu'on peut voir (ou en attente, par son lieu Google) et qui n'est pas refusé
- Évite spam et contenu inapproprié
- Les visites et les restaurants sont validés ou refusés à la main sur `/admin/visits` et
  `/admin/restaurants`. La file des visites montre le restaurant nouveau proposé avec une visite
  (adresse, position, région, doublons possibles, auteur) : « Approuver la visite et le
  restaurant » valide les deux dans la même transaction, chacun journalisé, si le restaurant est
  encore celui affiché (`restaurant_version`) ; ses propres boutons le décident seul et ramènent à
  la file des visites (`from=visits`). Refuser la visite laisse le restaurant en attente. Refuser un
  restaurant refuse aussi les visites en attente de son auteur, dans la même transaction, chacune
  journalisée (visites verrouillées avant leur restaurant, comme à la validation). Celles des autres
  comptes restent en attente : la file des visites propose de les déplacer, une par une ou toutes
  ensemble (fusion). Les files les montrent, et le bouton demande confirmation en les nommant ; si
  elles ont changé depuis l'affichage (`pending_visits`), le refus n'a pas lieu. Les visites d'un restaurant non publié se suivent dans
  la file des visites ; celle d'un restaurant publié montre sa ville et son adresse. La visite d'un restaurant
  refusé ne s'approuve pas : pas de bouton, et refus côté serveur ; une visite validée plus tôt n'est
  pas publiée (`Visit.published`). La décision
  porte sur la version affichée : si l'auteur a modifié la visite entre-temps,
  l'admin doit la relire
- Pour un compte ordinaire, les pages d'administration répondent 404
- Un compte a au plus 10 contenus en attente, visites et restaurants ensemble
  (`Moderatable::MAX_PENDING`) ; une visite avec son restaurant nouveau en prend deux, et une visite refusée se renvoie 3 fois au plus
  (`Visit::MAX_RESUBMISSIONS`, remis à zéro par une validation). Vérifié par `submit` et `revise`,
  le compte verrouillé. Modifier un contenu déjà en attente reste possible.
- La file va à tour de rôle entre les auteurs (`in_turn`)
- La file des restaurants signale ceux qui sont peut-être des doublons : même nom, sans accents,
  casse, ponctuation ni espaces, à moins de `Restaurant::DUPLICATE_DISTANCE` mètres, quel que soit
  leur état (`Restaurant.possible_duplicates`). Un avertissement pour les admins, sans blocage ni
  e-mail
- « Fusionner avec le restaurant… » et « Déplacer cette visite vers… » (`VisitMove`, `MoveTargets`) :
  le restaurant d'arrivée se choisit parmi les doublons possibles et les restaurants à moins de
  1 km, puis par nom ; jamais un refusé. Dans une transaction, chaque visite journalisée (`move`),
  le doublon supprimé ensuite (`merge`), son lieu Google passé au restaurant gardé s'il n'en a pas. Rien ne bouge si un compte a déjà une visite le même jour
  dans le restaurant d'arrivée (index unique), ni si le contenu a changé depuis l'affichage. Les
  visites gardent leur état
- `/admin/rejected` : les visites et restaurants refusés (seules les visites sans compte sont
  supprimées, 30 jours après), avec « Remettre en attente » (`restore!`, journalisé). La visite d'un
  restaurant refusé se déplace d'abord, ou attend que son restaurant revienne
- Chaque décision (validation, refus, remise en attente, déplacement, fusion, photo gardée ou retirée, tâches `admin:*`) ajoute une ligne à
  `moderation_actions` (`ModerationAction`), dans la même transaction : admin, action, type et
  identifiant de l'objet, date. Pour une photo, l'objet est sa visite ; pour une tâche, l'admin
  est vide. Pas de clé étrangère, donc le journal reste si l'objet ou l'admin est supprimé. Purge
  après un an (`ModerationAction::RETENTION`). Pas d'écran : `ModerationAction.where(subject: visite)`.

### Nommer un admin
Le compte doit être activé. À lancer sur le serveur :
```bash
bin/rails "admin:grant[adresse@exemple.fr]"
bin/rails "admin:revoke[adresse@exemple.fr]"
```

### Suspendre un compte
Avec l'adresse ou le pseudo, sur le serveur :
```bash
bin/rails "admin:suspend[pseudo]"
bin/rails "admin:unsuspend[pseudo]"
bin/rails "admin:reset_username[pseudo]"   # remplace le pseudo par « membre-… »
```
- Un compte suspendu (`suspended_at`, scope `User.active`) est déconnecté, ne peut plus se
  connecter, s'activer, se réinscrire ni changer de mot de passe, et ne reçoit plus d'e-mail.
  Les pages répondent comme pour un compte inconnu ou un lien expiré.
- Son contenu et son pseudo restent en place : aux admins de refuser ce qui doit l'être, et de
  remplacer le pseudo au besoin.
- Le dernier admin ne peut pas être suspendu. Un compte suspendu ne devient pas admin.
- Un compte suspendu jamais activé n'est pas purgé : son adresse reste prise.

## Déploiement en Production

### Variables d'environnement requises

Assurez-vous de configurer ces variables sur votre plateforme de déploiement (Hatchbox) :

```bash
# E-mails (Resend, voir la section Emails)
RESEND_API_KEY=...
MAILER_FROM="Un p’tit café ? <bonjour@mail.votre-domaine>"

# Domaine de l'application (seul domaine servi)
APP_HOST=votre-domaine

# Complétion d'adresse (Google Places)
GOOGLE_MAPS_API_KEY=your_actual_google_api_key

# Facultative : suivi des erreurs et des performances (voir « Suivi des erreurs »)
SENTRY_DSN=...

# Base de données, fournie par Hatchbox quand on lui en associe une
DATABASE_URL=postgresql://user:password@host:port/database

# Jobs (e-mails d'inscription et de mot de passe) : lancer Solid Queue dans Puma
SOLID_QUEUE_IN_PUMA=1

# Photos (S3, voir la section Photos)
S3_BUCKET=...
AWS_REGION=eu-north-1
AWS_ACCESS_KEY_ID=...
AWS_SECRET_ACCESS_KEY=...

# Rails
RAILS_ENV=production
RAILS_MASTER_KEY=your_master_key  # voir config/master.key
```

### Base de données

Une seule base, celle de `DATABASE_URL` : Solid Queue, Solid Cache et Solid Cable y ont
leurs tables, créées par les migrations ordinaires (`db:prepare` ou `db:migrate`). C'est
la configuration la plus simple avec Hatchbox, qui fournit une seule URL, et une seule
base est à sauvegarder. Pour monter une de ces gems, reporter ses nouvelles migrations
dans `db/migrate` (il n'y a plus de `db/*_schema.rb` séparé).

Sans processus Solid Queue, aucun e-mail ne part : définir `SOLID_QUEUE_IN_PUMA=1`, ou
lancer `bin/jobs` dans un processus à part.

### Suivi des erreurs et des performances

Quand `SENTRY_DSN` est définie (`config/initializers/sentry.rb`, `lib/error_tracking/`), le
serveur envoie à un suivi compatible Sentry. Pour l'activer, la définir dans Hatchbox puis
redéployer ou redémarrer ; pour le couper, la retirer. Sans elle, rien n'est envoyé.

- **Erreurs** (pages, jobs, pannes de Solid Queue) : classe, message nettoyé, lignes de code,
  contrôleur et action ou job, méthode et chemin sans paramètres. Une erreur de job part une
  fois, ses essais épuisés.
- **Traces** : une part des pages et des jobs (`SENTRY_TRACES_SAMPLE_RATE`, 0.2 par défaut, 0
  pour couper) : durées, requêtes SQL sans leurs valeurs, vues, cache (sans les clés). Ni
  `/up`, ni les fichiers statiques, ni les adresses sans contrôleur.
- **Santé des versions** : décompte des requêtes réussies et en erreur, sans identifiant
  (`/up` excepté). Il faut le fichier `REVISION`.
- **Journaux** (`SENTRY_LOGS=0` pour les couper) : une ligne par requête et par job, et nos
  avertissements et erreurs, ceux dont le message commence par `[sujet]`. Ceux de Rails et
  des gems ne partent pas.
- **Ne partent jamais** : e-mail, texte des notes, mot de passe, jeton, cookie, en-têtes, IP,
  compte, corps des requêtes, arguments des jobs. Dans un message, seule la première ligne
  reste ; adresses e-mail, IP, jetons et mots de passe sont masqués, et tout ce qui est entre
  guillemets, sauf un nom de méthode, de colonne, de contrainte… Une valeur écrite sans
  guillemets dans un message ne serait pas reconnue : entourer de guillemets toute saisie
  citée dans une erreur, ou ne pas la citer.
- Envoi en arrière-plan (1 s pour se connecter, 2 s pour répondre) ; un suivi injoignable
  ou plein fait perdre des envois, sans ralentir les pages.
- Tout nouveau champ à envoyer s'ajoute aux listes de `lib/error_tracking/scrub.rb`, et au
  test (`test/integration/error_tracking_test.rb`).

### SSL/HTTPS, domaine et CSP

- `force_ssl` et `assume_ssl` sont actifs (cookies « secure », HSTS sans sous-domaines) :
  l'application doit toujours être derrière le proxy TLS de Hatchbox.
- Seul le domaine `APP_HOST` (sans `https://` ni port) est servi ; sans lui, tout répond
  403 sauf `/up`.
- La CSP (`config/initializers/content_security_policy.rb`) autorise les tuiles
  OpenStreetMap. Google Places (`GOOGLE_MAPS_API_KEY`) n'est autorisé que sur la nouvelle
  visite sans restaurant choisi (`GooglePlaces`) : le formulaire d'un restaurant nouveau y est
  affiché après une recherche ou une saisie refusée, et caché avant (pour « Chercher autour de moi
  chez Google »). Cette page se charge et se quitte sans Turbo, et le script n'est demandé qu'après
  un clic sur « Chercher une adresse » ou « Chercher autour de moi chez Google ». Le restaurant
  connu d'un lieu est demandé à l'application elle-même (`connect-src 'self'`, inchangé). En cas de page cassée, `CSP_REPORT_ONLY=1` la passe en simple signalement dans la
  console du navigateur.
  Ne pas écrire d'attribut `style=""` ni de gestionnaire `onclick=""`.
- `Permissions-Policy: geolocation=(self), camera=(), microphone=()` sur toutes les réponses, pages d'erreur
  comprises (`lib/middleware/permissions_policy_header.rb` ; Rails n'écrit que l'ancien `Feature-Policy`). Les champs
  photo ne demandent pas la caméra à la page : `capture` ouvre l'appareil photo du téléphone.

### Partager sur les réseaux
- **Pied de page** (pour tous, un `<details>` qui s'ouvre sans JavaScript) et **Mon compte**, zone
  « Mon équipe » (selon l'équipe, avec un lien vers sa page) : `shared/_share`, un seul composant.
  Sans JavaScript : liens simples (Facebook, X, WhatsApp, Bluesky, LinkedIn, e-mail) et le lien
  dans un champ en lecture seule. Avec : `share_controller.js` (logique dans
  `app/javascript/share/share.js`, testée par `test/javascript/share_test.mjs`) montre
  « Partager » (Web Share API) si `navigator.share` existe, et « Copier le lien » (presse-papiers,
  repli sur `execCommand`).
- **Aucun script, iframe ni image d'un réseau**, aucun paramètre de suivi : les liens sont
  construits par `ShareHelper::NETWORKS` (texte et lien encodés en `%20`, `target=_blank`,
  `rel="noopener noreferrer"`). La CSP ne change pas. Un nouveau réseau = une ligne dans
  `NETWORKS` ; si on ajoute un script ou une image venant d'un réseau, la page Données
  personnelles n'est plus vraie.
- **Aperçus** : `ShareHelper#social_meta_tags` (dans le layout) écrit les balises `og:` et
  `twitter:` de chaque page : titre, description (`content_for :description`), image
  (`content_for :share_image`, « generic », « stop » ou « love »), `og:url` sans requête,
  `og:locale` selon la langue. Adresses absolues avec `APP_HOST` (sinon celle de la requête).
- **Images** 1200 × 630 dans `public/partage/` (servies avec un cache d'un an : en changer une,
  c'est changer son nom, dans `ShareHelper::IMAGES`). Générées par `script/share_images.rb`
  (Chromium et ImageMagick, mascottes de `shared/_mascot`, Lilita One). Aucun texte à traduire.
- **Pages d'équipe** `/equipes/stop` et `/equipes/love` (`TeamPagesController`, route contrainte à
  ces deux valeurs, sans compte, tout navigateur) : slogan, mascotte, points de l'équipe lus dans
  `Scoreboard.global` (ni pseudo ni donnée personnelle), « Rejoindre
  l'équipe ». Ce bouton mène à `/sign_up?team=love` : une valeur valide est gardée dans
  `session[:proposed_team]` (cookie de session existant), toute autre est ignorée. L'activation
  (`ActivationsController#edit`) la coche d'avance ; rien n'est enregistré avant le formulaire, et
  l'équipe reste modifiable. Si le lien de l'e-mail s'ouvre dans un autre navigateur, rien n'est
  coché. Le lien de l'e-mail ne porte pas l'équipe.
- Vérifié à la main : 360 px sans défilement horizontal, `navigator.share` simulé. Les aperçus réels
  (WhatsApp, Facebook, X) se vérifient après déploiement avec les outils de débogage des réseaux.

### Galerie de l'accueil

`Gallery` (`app/models/gallery.rb`) donne une vignette par visite : sa première photo
(`ordered_photos.first`). Seules comptent les visites validées (`Visit.published`, donc de
restaurants publiés) qui ont au moins une photo ; les visites remplacées y restent, puisqu'elles
sont toujours publiques ; la plus récente d'abord (`created_at`, `id`).

- **Filtres** dans l'adresse, en GET : `team` (`stop`, `love`), `served` (`speculoos`, `other`,
  `nothing`), `region` (clé de `Region`). Une valeur inconnue, ou qui n'est pas du texte, est
  ignorée. La liste des régions ne reprend que celles qui ont une visite dans la galerie, quels
  que soient les autres filtres. Le formulaire est un formulaire GET avec un bouton « Filtrer » :
  tout marche sans JavaScript, et l'adresse se partage.
- **Pages** : `page` (`PAGE_SIZE` = 12, au plus `MAX_PAGE`), « Voir plus » et « Photos plus
  récentes » sont des liens qui gardent les filtres. Chaque page est lue avec une ligne de plus
  que la taille, pour savoir s'il y en a une suivante.
- **Requêtes** : quatre pour une page (visites, restaurants, photos, fichiers), une pour les
  régions, quel que soit le nombre de vignettes (test de requêtes constantes).
- **Aucune fuite** : ni auteur ni pseudo dans la galerie (l'équipe est celle de la visite) ; une
  visite non publique ou un restaurant non publié n'y est jamais, même pour son auteur ou un
  admin : la galerie est la vue publique.
- **Photos** : les vignettes passent par `VisitPhotosController` (variante `thumb`,
  `Visit.visible_to`, cache public de 5 minutes pour une visite publiée), comme partout. Elles
  ont leurs dimensions et se chargent au fil du défilement (`loading="lazy"`). Les vignettes ont
  toutes les mêmes proportions (4/3, image recadrée) ; le nom du restaurant, dans la même
  vignette, tient lieu de texte de remplacement (`alt` vide).
- **Bouton « Ajouter une visite »** : sur petit écran, un bloc `sticky` en dernier élément de
  l'accueil (`#sticky-add-visit`, masqué dès `md`). Il suit le défilement, puis se pose avant
  le pied de page : il ne recouvre ni le contenu ni le pied de page. `scroll-padding-bottom`
  garde visible l'élément qui prend le focus.
- La **ville** d'une vignette est celle de l'adresse (`Region.city`) ; sans code postal
  français, elle n'est pas affichée.

### Page Restaurants

`RestaurantList` (`app/models/restaurant_list.rb`) porte la liste et la carte, avec les mêmes
filtres, tous dans l'adresse (formulaire GET : tout marche sans JavaScript, sauf la carte, cachée
tant que son contrôleur n'a pas démarré). Le lien « Restaurants » est dans le menu ; « Tous les
restaurants » sous la galerie y mène aussi.

- **Seulement les restaurants publiés** (`Restaurant.published`), pour tout le monde : ni le
  restaurant en attente de son auteur, ni celui d'un admin ; leurs fiches restent ouvertes à
  l'auteur et aux admins. Rien d'un restaurant non publié n'est dans le JSON.
- **Filtres** : `q` (nom ou ville), `region` (clé de `Region`), `biscuit` (dernier biscuit vu :
  `speculoos`, `other`, `nothing`, ou `none` = pas encore de tasse). Une valeur inconnue ou qui n'est pas du texte est ignorée.
  `q` utilise `Restaurant.matching`, la même logique que la recherche du formulaire de visite
  (sans accents ni casse, chaque mot, 6 mots, 100 caractères) ; une requête sans mot à chercher
  (une lettre seule) ne trouve rien et le dit.
- **Liste** : 24 par page (`PAGE_SIZE`), par nom, au plus 200 pages ; liens « Restaurants
  suivants » et « précédents » qui gardent les filtres. Dernier biscuit vu seul sur les cartes, jamais de note.
  Requêtes : restaurants (une ligne de plus que la page, pour savoir s'il y a une suite) et derniers
  biscuits (`Visit.latest_biscuits`), plus les régions proposées ; avec `biscuit`, le dernier biscuit est
  d'abord lu pour tous les restaurants que les autres filtres retiennent (une requête), puis la page est
  lue : à des dizaines de milliers de restaurants, il faudrait le garder en base.
- **Carte** : le contrôleur Stimulus charge `GET /restaurants.json` pour la zone affichée, 300 ms
  après chaque déplacement (la requête précédente est annulée ; les marqueurs qui restent dans la
  zone sont gardés, avec leur bulle ouverte). Elle suit les filtres (adresse du JSON dans
  `data-map-url-value`) et se cadre sur les restaurants retenus quand on filtre
  (`data-map-extent-value`, `RestaurantList#extent`). Sans bornes valides, 400 : il n'y a plus de
  JSON de tous les restaurants. Bornes : quatre nombres décimaux (au plus trois chiffres avant la
  virgule et dix après), latitude de -90 à 90, longitude de -180 à 180, sud < nord et ouest < est ;
  sinon 400, sans corps. La carte réduit sa zone au globe avant d'envoyer.
- **Regroupement** : jusqu'à `MARKER_LIMIT` (100) restaurants dans la zone, des marqueurs (`id`,
  `name`, `address`, `latitude`, `longitude`, `match` : l'avantage et son libellé, rien d'autre).
  Au-delà, des groupes sur une grille de 6 x 6 cases (une requête `GROUP BY`) : `count`,
  position moyenne et `bounds` de la case ; un clic ou Entrée sur un groupe zoome dessus. Une zone
  de moins de 0,0015° (environ 150 m) montre toujours des marqueurs, au plus 100. Réponse :
  `{ restaurants: [...], clusters: [...] }`, l'un des deux vide. Pas de dépendance de plus.
- **Limite de débit**, par réseau (`client_network`) : 300 pages et zones par minute, comptées
  ensemble ; 429 (page d'erreur, ou sans corps pour le JSON). L'accueil et les fiches ont chacun la
  leur, de 300 aussi : beaucoup de visiteurs peuvent partager une connexion.

### Photos

Les routes d'Active Storage ne sont pas dessinées (`config.active_storage.draw_routes = false`) :
elles ne connaissent ni la connexion ni la modération.

**Variables Hatchbox** (`config/storage.yml`) : `S3_BUCKET`, `AWS_REGION` (`eu-north-1`),
`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`. Le nom du bucket ne figure dans aucun fichier
du dépôt. S'il manque une variable, l'application démarre (et `assets:precompile` passe), un
avertissement est écrit dans les logs, et les photos sont refusées ; l'erreur nomme les
variables manquantes, jamais leur valeur.

**Bucket** : privé, « Block Public Access » activé, sans CORS (pas d'envoi direct). Versions
désactivées, ou avec une règle qui expire les anciennes versions : sinon une photo
supprimée y resterait. L'utilisateur IAM n'a besoin que de :

| Action | Sur |
|---|---|
| `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` | les objets du bucket (`arn:aws:s3:::NOM/*`) |
| `s3:ListBucket` | le bucket (`arn:aws:s3:::NOM`) |

**Créer la clé** (à faire une fois, par le propriétaire du compte AWS) :

1. Console AWS → IAM → Users → l'utilisateur de l'application → Security credentials →
   Create access key → « Application running outside AWS ».
2. Copier les deux valeurs directement dans les variables Hatchbox, avec `S3_BUCKET` et
   `AWS_REGION`. Ne pas garder le fichier CSV, ne les mettre ni dans un `.env`, ni dans le
   dépôt, ni dans un message.
3. Redéployer, puis vérifier sur le serveur :
   `bin/rails runner 'p ActiveStorage::Blob.service.exist?("verification")'` doit répondre
   `false`. Une erreur `Forbidden` désigne les droits ou la clé, `NoSuchBucket` ou une
   redirection le nom ou la région.
4. Ajouter une photo à une visite, l'afficher, la retirer.

Pour changer de clé : en créer une seconde, remplacer les variables, redéployer, vérifier,
puis désactiver et supprimer l'ancienne. En cas de fuite, la désactiver d'abord.

**libvips** : à installer sur chaque serveur web (`apt-get install libvips42t64`, ou
`libvips42` avant Ubuntu 24.04), puis redémarrer l'application.
`bin/rails runner 'p Visit::PhotoFile.vips_available?'` doit répondre `true`.

**Charge** : le réencodage se fait pendant la requête, une image à la fois par processus :
0,4 s pour une photo de téléphone de 8 mégapixels, jusqu'à 1,5 s et 130 Mo de mémoire
pour un JPEG de 65 mégapixels. Une photo attend son tour 5 s au plus (`Visit::PhotoFile::MAX_WAIT`),
puis la personne est invitée à réessayer ; un PNG ou un WebP, décodé en entier, coûte environ 10 Mo par mégapixel, d'où sa limite à 25
(`VIPS_CONCURRENCY=1` ou `2` limite les deux sur un petit serveur). L'affichage passe par l'application : chaque photo occupe un thread Puma le temps
d'une lecture sur S3 (quelques dizaines de millisecondes), là où une redirection vers une
adresse S3 signée ne coûterait rien, mais resterait valable après un retrait. Avec les 3
threads par défaut, compter 30 à 60 photos par seconde et par processus, et les pages sont
servies par ces mêmes threads. Si cela devient une gêne : `WEB_CONCURRENCY` ou
`RAILS_MAX_THREADS`, puis un CDN qui respecte `Cache-Control`.

**Taille des requêtes** : Puma refuse (413) au-delà de 80 Mo (`config/puma.rb`), soit 5
photos de 15 Mo ; le formulaire vérifie nombre et taille avant l'envoi. Caddy, le proxy de
Hatchbox, n'a pas de limite par défaut. Pour couper plus tôt, dans le bloc du site, si
Hatchbox permet de le modifier :

```
request_body {
    max_size 80MB
}
```

Une limite plus basse ailleurs (CDN, autre proxy) doit laisser passer 76 Mo (cinq photos de 15 Mo et le reste du formulaire). Au-delà, la personne voit une page d'erreur brute, que seul un envoi sans JavaScript peut provoquer.

**Sauvegardes** : la base et le bucket vont ensemble, et la sauvegarde de la base ne contient
pas les photos. Copier le bucket ailleurs (réplication, AWS Backup ou `aws s3 sync` avec une
autre clé, en lecture seule). Après une restauration de la base, les photos supprimées
depuis la sauvegarde sont introuvables (404), et les fichiers ajoutés depuis restent sur S3
sans que l'application les connaisse. Une copie garde les photos supprimées : lui donner une
durée de conservation courte.

**Coûts** (ordres de grandeur, à vérifier sur <https://aws.amazon.com/s3/pricing/>) : une
photo et ses variantes pèsent 0,2 à 1 Mo, soit moins de 0,03 $ par mois pour 1000 photos.
Un ajout fait 7 requêtes S3 par photo, un affichage une seule : quelques centimes pour
100 000 affichages. Le poste à surveiller est le trafic sortant de S3 vers le serveur (environ
0,09 $ par Go au-delà de la part gratuite), d'où le cache de cinq minutes, les limites par
réseau et le refus des affichages depuis d'autres sites. Prévoir une alerte AWS Budgets.

## Commandes Utiles

```bash
# Lancer le serveur
bin/dev

# Créer/migrer la DB
mise exec -- bin/rails db:create db:migrate

# Console Rails
mise exec -- bin/rails console

# Vérifier les routes
mise exec -- bin/rails routes

# Vérifier l'autoloading
mise exec -- bin/rails zeitwerk:check

# Lancer les tests (minitest, fixtures dans test/fixtures)
mise exec -- bin/rails db:test:prepare test

# Tests JavaScript (Node, sans dépendance). En CI : resize_test.mjs par le workflow, les autres
# par minitest (test/integration/javascript_test.rb)
node --test test/javascript/*.mjs
```

## Structure des Fichiers Clés

```
app/
├── controllers/
│   ├── concerns/
│   │   ├── authentication.rb
│   │   ├── google_places.rb (adresse du script et CSP de Google Places)
│   │   └── password_confirmation.rb (essais du mot de passe redemandé)
│   ├── accounts/ (mot de passe, autres connexions, suppression)
│   ├── admin/
│   │   └── visits_controller.rb (file de modération)
│   ├── activations_controller.rb
│   ├── password_resets_controller.rb
│   ├── registrations_controller.rb
│   ├── home_controller.rb (accueil : grand match et galerie)
│   ├── restaurants_controller.rb (index : page et JSON par zone, show, place)
│   ├── sessions_controller.rb
│   ├── visit_photos_controller.rb (affichage des photos)
│   └── visits_controller.rb (visites de l'utilisateur ; sans restaurant : recherche, ou ajout avec la visite)
├── javascript/
│   └── controllers/
│       ├── flash_controller.js (auto-dismiss flash messages)
│       ├── map_controller.js (Leaflet.js, marqueurs et groupes de la zone affichée)
│       └── places_autocomplete_controller.js (Google Places, gmp-place-autocomplete)
├── models/
│   ├── user.rb (activation workflow)
│   ├── restaurant.rb (recherche, lieu de Google)
│   ├── region.rb (région déduite du code postal, ville)
│   ├── gallery.rb (galerie de l'accueil : filtres, page)
│   ├── restaurant_list.rb (page Restaurants : filtres, page, zone de la carte)
│   ├── scoring.rb (questions, barème, seuils)
│   ├── match.rb (notes des équipes, avantage)
│   ├── visit.rb
│   ├── visit/ (photos : vérification, réencodage, stockage)
│   └── reaction.rb (ALLOWED_EMOJIS)
├── mailers/
│   └── user_mailer.rb (activation, password_reset)
└── views/
    ├── shared/
    │   ├── _navigation.html.erb
    │   ├── _flash.html.erb
    │   └── _error_messages.html.erb
    ├── sessions/
    ├── registrations/
    ├── activations/
    ├── password_resets/
    ├── home/ (index, _gallery, _shot : l'accueil)
    ├── restaurants/
    │   ├── index.html.erb (recherche, filtres, carte Leaflet, liste)
    │   └── _restaurant_card.html.erb
    ├── visits/
    │   ├── find_restaurant.html.erb (« Quel restaurant ? », puis restaurant nouveau)
    │   └── _form.html.erb (avec, au besoin, _restaurant_search et _restaurant_fields)
    └── user_mailer/

config/
├── locales/
│   ├── fr.yml (+ traductions restaurants)
│   └── en.yml (+ traductions restaurants)
├── database.yml (PostgreSQL Docker config)
└── importmap.rb (Leaflet.js pinned)
```

## Prochaines Étapes Recommandées

1. **Système de modération**
   - Interface admin pour valider les restaurants
   - Filtres pour afficher uniquement le contenu modéré

## Notes Additionnelles

- Le projet utilise Solid* (SolidCache, SolidQueue, SolidCable) - les nouvelles gems Rails 8
- La production est déployée avec Hatchbox, qui lit la version de Ruby dans le `Gemfile` (`ruby "4.0.10"`), pas dans `mise.toml`
- Le Dockerfile sert uniquement à construire et lancer une image en local, pas à la prod
- GitHub Actions CI est configuré (`.github/workflows/ci.yml`)

---

**Date de dernière mise à jour:** 2026-12-02
**Version Rails:** 8.1.4.1
**Version Ruby:** 4.0.10
