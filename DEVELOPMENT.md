# Stop aux Speculoos - Documentation de Développement

## Vue d'ensemble du projet

"Stop aux Speculoos" est un mouvement ludique contre les speculoos industriels servis avec le café dans les restaurants. Le site permet aux utilisateurs de :

- Noter les restaurants selon ce qu'ils servent avec le café (speculoos vs alternatives)
- Visualiser une carte interactive des restaurants avec un code couleur basé sur les votes
- S'engager via un manifeste à ajuster leurs notes sur les sites d'avis
- Partager des photos et commentaires de leurs visites

**Ton du projet:** Sérieux mais léger, aucun militantisme agressif. Focus sur la qualité de l'expérience café.

## Stack Technique

### Backend
- **Rails:** 8.1.4.1
- **Ruby:** 4.0.10 (via mise)
- **Base de données:** PostgreSQL (via Docker, port 5432)
- **Authentification:** Maison avec `has_secure_password` et `generate_token_for`
- **Emails:** Resend via SMTP (production), letter_opener_web (développement)
- **Storage:** ActiveStorage (local en dev, prévu pour cloud en prod)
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
- username: string (unique, 3-20 chars, choisi à l'activation ; lettres latines, accents acceptés)
- username_skeleton: string (unique ; refuse les pseudos ressemblants : sans accents ni séparateurs, 0 = o, 1 = l)
- password_digest: string (nullable jusqu'à activation)
- activated_at: datetime
- admin: boolean (default: false, jamais attribuable par un formulaire)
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
3. User clique sur le lien → formulaire pour choisir son pseudo et son mot de passe
4. Soumission → compte activé (`activated_at` set) + connexion auto

**Confidentialité des comptes :** connexion, inscription et mot de passe oublié répondent
pareil que le compte existe ou non. L'inscription et le mot de passe oublié ne consultent
pas les comptes pendant la requête : `SignUpJob` et `PasswordResetJob` s'en chargent
(Solid Queue doit donc tourner). Leur argument est l'adresse chiffrée (`SealedEmail`). S'inscrire avec l'adresse d'un compte activé lui envoie
un e-mail `already_registered` ; avec celle d'un compte en attente, un nouveau lien.

**Comptes jamais activés :** supprimés chaque nuit après 30 jours sans nouvelle demande
d'inscription (`PurgeUnactivatedAccountsJob`), sauf s'ils ont du contenu.

**Limitation de débit** (`rate_limit`, réponse 429) :

| Action | Par réseau | Par adresse e-mail |
|---|---|---|
| Connexion | 10 en 3 min | 20 par heure |
| Inscription | 10 par heure | 3 par heure |
| Mot de passe oublié | 10 par heure | 3 par heure |
| Activation, nouveau mot de passe | 20 en 10 min | – |

Ajout d'un restaurant ou d'une visite : 10 par heure et par compte.

Un réseau est une adresse IPv4 ou un /64 IPv6. Les compteurs sont dans `Rails.cache` :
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

### Restaurant
```ruby
- name: string (required)
- address: text (required)
- latitude: decimal(10,6)
- longitude: decimal(10,6)
- moderated: boolean (default: false)
- rejected_at: datetime (restaurant refusé, conservé mais non publié)
- user_id: auteur (facultatif : inconnu pour les restaurants d'avant cette colonne)
```

**Relations:**
- `has_many :visits`
- `has_many :reactions` (polymorphic)

**Méthodes clés:**
- `speculoos_free_percentage`: calcule % de visites sans speculoos
- `visit_statistics`: décompte des visites validées (total, avec, sans speculoos)
- `marker_color`: retourne 'green' (100% sans), 'orange' (<100%), 'red' (100% avec)

### Visit
```ruby
- user_id: references
- restaurant_id: references
- has_speculoos: boolean (required)
- comment: text (max 1000 chars)
- moderated: boolean (default: false)
- rejected_at: datetime (visite refusée, conservée mais non publiée)
```

**États:** en attente (`moderated: false`, sans `rejected_at`), validée
(`approve!`), refusée (`reject!`).

**Relations:**
- `belongs_to :user`
- `belongs_to :restaurant`
- `has_many :reactions` (polymorphic)
- `has_many_attached :photos` (max 5, JPEG/PNG/WebP, 5 Mo et 25 mégapixels chacune) : ni saisie ni affichage pour l'instant

**Photos :** `Visit::PhotoCheck` décode chaque photo avec libvips, sans se fier au type
annoncé. Sans libvips (paquet `libvips42t64`, ou `libvips42` avant Ubuntu 24.04), toute
photo est refusée et le reste de l'application fonctionne ; en local, les tests concernés
sont passés (`skip`), en CI ils échouent.

**Méthodes clés:**
- `visible_to(user)`: visites validées, plus les siennes ; tout pour un admin
- `revise(attributes)`: modification par l'auteur, renvoie la visite en modération si elle change

**Variants photos** (WebP, orientation appliquée, sans métadonnées ; l'original garde les
siennes, ne pas le publier) **:**
- `:thumb` (200x200)
- `:medium` (800x600)

### Reaction
```ruby
- reactable_type: string (polymorphic)
- reactable_id: bigint (polymorphic)
- user_id: references
- emoji: string (👍 ❤️ 😄 😮 😢 😡)
```

**Contraintes:**
- Un user ne peut réagir qu'une fois par item (unique index)

## Routes Principales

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
- `GET /` → Restaurants#index (carte + liste)
- `GET /restaurants/:id` → Restaurants#show (statistiques et visites validées)
- `resources :restaurants` : index, show, new, create (ni modification ni suppression par le web), avec nested visits et reactions
- `GET|POST /restaurants/:id/visits…` → Visits#new, create (comptes connectés, 10 créations par heure et par personne)
- `GET /visits` → Visits#index (« mes visites »)
- `GET /visits/:id` → Visits#show (visite validée, ou la sienne, ou admin)
- `/visits/:id` → Visits#edit, update, destroy (auteur seulement, sinon 404)
- `GET /admin/visits` → Admin::Visits#index (file de modération, admins seulement)
- `PATCH /admin/visits/:id/approve` et `/reject` → décision de l'admin
- `/admin/restaurants` : mêmes actions pour les restaurants
- `GET /manifesto` → Pages#manifesto

## Configuration Requise

### Variables d'environnement (.env)
```bash
# Pas nécessaire en développement (letter_opener_web capture les e-mails) :
# RESEND_API_KEY, MAILER_FROM et APP_HOST ne servent qu'en production.

# Nécessaire quand l'intégration Google Places sera faite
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
- `MAILER_FROM` : expéditeur, sur le domaine vérifié dans Resend (ex. `Stop aux Speculoos <bonjour@mail.exemple.fr>`)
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
   - Fiche d'un restaurant : statistiques et visites validées
   - Vue index avec carte interactive Leaflet.js
   - Markers colorés selon `speculoos_free_percentage` (vert/orange/rouge)
   - API JSON pour chargement dynamique des restaurants
   - Modal de création de restaurant avec Turbo Frame
   - Intégration Google Places API (nouvelle API avec `gmp-place-autocomplete`)
   - Autocomplete d'adresse avec remplissage automatique des coordonnées
   - Stimulus controllers: `map`, `modal`, `places-autocomplete`, `flash`
   - Mise à jour en temps réel de la carte et liste via Turbo Streams
   - Traductions FR/EN pour les formulaires et validations

7. **Visites (sans photo) et modération**
   - Controller Visits : plusieurs visites par personne et par restaurant
   - Publication après validation par un admin (`/admin/visits`)
   - Liste « mes visites », avec l'état de chacune

### 🚧 À Faire

1. **Restaurants - Fonctionnalités avancées**
   - Actions edit et update pour modifier un restaurant

2. **Système de Visites**
   - Photos (upload, affichage, stockage S3 en région UE)
   - Pagination des listes de visites

3. **Réactions Polymorphiques**
   - Controller Reactions (create, destroy)
   - Boutons réactions avec emojis
   - Compteurs de réactions
   - UI pour afficher qui a réagi

4. **Page Manifeste**
   - Controller Pages
   - Vue manifesto avec contenu statique HTML
   - Mise en page Tailwind

5. **Système de Modération**
   - Validation manuelle des photos
   - API d'IA pour modération auto (OpenAI/Claude)

6. **Cache & Performance**
   - Cache des calculs de `speculoos_free_percentage`
   - Fragment caching pour la carte
   - CDN pour ActiveStorage (Cloudinary/S3)
   - Optimisation des requêtes N+1

7. **Mobile & UX**
   - Tests responsive sur mobile
   - Touch-friendly pour la carte
   - PWA configuration (optionnel)

## Décisions Techniques Importantes

### Pourquoi authentification maison plutôt que Devise?
- Rails 8 fournit `generate_token_for` qui simplifie énormément
- Plus léger et adapté aux besoins précis du projet
- Workflow d'activation custom (email → définir password)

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
- Une visite n'est publique que si son restaurant l'est ; on n'ajoute de visite qu'à un restaurant qu'on peut voir et qui n'est pas refusé
- Évite spam et contenu inapproprié
- Les visites et les restaurants sont validés ou refusés à la main sur `/admin/visits` et
  `/admin/restaurants`. La décision
  porte sur la version affichée : si l'auteur a modifié la visite entre-temps,
  l'admin doit la relire
- Pour un compte ordinaire, les pages d'administration répondent 404

### Nommer un admin
Le compte doit être activé. À lancer sur le serveur :
```bash
bin/rails "admin:grant[adresse@exemple.fr]"
bin/rails "admin:revoke[adresse@exemple.fr]"
```

### Calcul de couleur des markers
- Calculé dynamiquement via `marker_color`
- Basé uniquement sur les visites modérées
- Vert = 100% sans speculoos, Rouge = 100% avec, Orange = mixte

## Déploiement en Production

### Variables d'environnement requises

Assurez-vous de configurer ces variables sur votre plateforme de déploiement (Hatchbox) :

```bash
# E-mails (Resend, voir la section Emails)
RESEND_API_KEY=...
MAILER_FROM="Stop aux Speculoos <bonjour@mail.votre-domaine>"

# Domaine de l'application (seul domaine servi)
APP_HOST=votre-domaine

# Google Maps (quand implémenté)
GOOGLE_MAPS_API_KEY=your_actual_google_api_key

# Base de données, fournie par Hatchbox quand on lui en associe une
DATABASE_URL=postgresql://user:password@host:port/database

# Jobs (e-mails d'inscription et de mot de passe) : lancer Solid Queue dans Puma
SOLID_QUEUE_IN_PUMA=1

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

### SSL/HTTPS, domaine et CSP

- `force_ssl` et `assume_ssl` sont actifs (cookies « secure », HSTS sans sous-domaines) :
  l'application doit toujours être derrière le proxy TLS de Hatchbox.
- Seul le domaine `APP_HOST` (sans `https://` ni port) est servi ; sans lui, tout répond
  403 sauf `/up`.
- La CSP (`config/initializers/content_security_policy.rb`) autorise les tuiles
  OpenStreetMap et, si `GOOGLE_MAPS_API_KEY` est définie, Google Places. En cas de page
  cassée, `CSP_REPORT_ONLY=1` la passe en simple signalement dans la console du navigateur.
  Ne pas écrire d'attribut `style=""` ni de gestionnaire `onclick=""`.

### ActiveStorage en production

Les routes d'Active Storage ne sont pas dessinées (`config.active_storage.draw_routes = false`) :
elles ne connaissent ni la connexion ni la modération. Quand les photos arriveront dans
l'interface, les servir par un contrôleur qui passe par `Visit.visible_to(current_user)`.

Par défaut, le projet utilise le stockage local. Pour la production, configurez un service cloud dans `config/storage.yml` :
- Amazon S3
- Google Cloud Storage
- Azure Storage
- Cloudinary

Puis modifiez `config/environments/production.rb` :
```ruby
config.active_storage.service = :amazon  # ou :google, :azure, etc.
```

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
```

## Structure des Fichiers Clés

```
app/
├── controllers/
│   ├── concerns/
│   │   └── authentication.rb
│   ├── admin/
│   │   └── visits_controller.rb (file de modération)
│   ├── activations_controller.rb
│   ├── password_resets_controller.rb
│   ├── registrations_controller.rb
│   ├── restaurants_controller.rb (index avec JSON API, show, new, create)
│   ├── sessions_controller.rb
│   └── visits_controller.rb (visites de l'utilisateur, sans photo)
├── javascript/
│   └── controllers/
│       ├── flash_controller.js (auto-dismiss flash messages)
│       ├── map_controller.js (Leaflet.js, markers, reload on events)
│       ├── modal_controller.js (gestion modale, ESC, backdrop)
│       └── places_autocomplete_controller.js (Google Places, gmp-place-autocomplete)
├── models/
│   ├── user.rb (activation workflow)
│   ├── restaurant.rb (marker_color, speculoos_free_percentage)
│   ├── visit.rb (photos validation)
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
    ├── restaurants/
    │   ├── index.html.erb (carte Leaflet + liste)
    │   ├── new.html.erb (modal Turbo Frame)
    │   ├── create.turbo_stream.erb (mise à jour temps réel)
    │   └── _restaurant_card.html.erb
    └── user_mailer/

config/
├── locales/
│   ├── fr.yml (+ traductions restaurants)
│   └── en.yml (+ traductions restaurants)
├── database.yml (PostgreSQL Docker config)
└── importmap.rb (Leaflet.js pinned)
```

## Prochaines Étapes Recommandées

1. **Système de visites**
   - Upload de photos (max 5, validations taille/format)
   - Galerie photos

2. **Système de réactions**
   - Controller Reactions (create, destroy)
   - Boutons réactions avec emojis (👍 ❤️ 😄 😮 😢 😡)
   - Afficher compteurs sur restaurants et visites
   - UI pour voir qui a réagi

3. **Page manifeste**
   - Controller Pages
   - Vue manifesto avec contenu statique HTML
   - Mise en page Tailwind
   - Appel à l'action pour s'inscrire

4. **Système de modération**
   - Interface admin pour valider les restaurants
   - Filtres pour afficher uniquement le contenu modéré

## Notes Additionnelles

- Le projet utilise Solid* (SolidCache, SolidQueue, SolidCable) - les nouvelles gems Rails 8
- La production est déployée avec Hatchbox, qui lit la version de Ruby dans le `Gemfile` (`ruby "4.0.10"`), pas dans `mise.toml`
- Le Dockerfile sert uniquement à construire et lancer une image en local, pas à la prod
- GitHub Actions CI est configuré (`.github/workflows/ci.yml`)

---

**Date de dernière mise à jour:** 2026-01-23
**Version Rails:** 8.1.4.1
**Version Ruby:** 4.0.10
