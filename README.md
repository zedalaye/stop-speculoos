# Un p’tit café ?

Pour ou contre le speculoos avec le café ?

Il y a ceux qui adorent leur speculoos avec le café, et ceux qui rêvent d'autre chose. Chacun choisit son équipe, note ses fins de repas au restaurant, et on voit qui l'emporte.

## Concept

« Un p’tit café ? » est une plateforme communautaire où les utilisateurs peuvent :

- 📍 Découvrir les restaurants sur une carte interactive
- ✅ Choisir leur équipe (Stop Speculoos ou Love Speculoos), puis noter ce qui accompagne la boisson et le soin reçu
- 📸 Partager des photos de leurs expériences
- 💬 Laisser des commentaires
- 🗺️ Voir, pour chaque restaurant, la note de chaque équipe et qui a l'avantage

## Technologies

- **Backend:** Ruby on Rails 8.1.4.1
- **Frontend:** Tailwind CSS v4, Stimulus, Turbo
- **Base de données:** PostgreSQL
- **Carte:** Leaflet.js (à venir)
- **API:** Google Places pour l'autocomplete d'adresses (à venir)
- **Emails:** Resend (SMTP) en production, letter_opener_web en développement

## Prérequis

- Ruby 4.0.10 (géré via [mise](https://mise.jdx.dev/))
- PostgreSQL (accessible via Docker sur localhost:5432)
- Node.js (pour Tailwind)

## Installation

1. **Cloner le dépôt**
   ```bash
   git clone https://github.com/zedalaye/stop-speculoos.git
   cd stop-speculoos
   ```

2. **Installer Ruby avec mise**
   ```bash
   mise install
   ```

3. **Installer les dépendances**
   ```bash
   mise exec -- bundle install
   ```

4. **Configurer les variables d'environnement** (optionnel en dev)
   ```bash
   cp .env.example .env
   # Les emails utilisent letter_opener_web en dev (pas besoin de Resend)
   # GOOGLE_MAPS_API_KEY active l'autocomplete d'adresses
   # Rails ne charge pas .env tout seul : exporter les variables
   set -a; . ./.env; set +a
   ```

5. **Créer et migrer la base de données**
   ```bash
   mise exec -- bin/rails db:create db:migrate
   ```

6. **Lancer le serveur**
   ```bash
   mise exec -- bin/dev
   ```

L'application sera accessible sur [http://localhost:3000](http://localhost:3000)

## Tests

Les tests utilisent minitest, le framework par défaut de Rails (`test/`), avec
des fixtures (`test/fixtures/`) et la base `stop_speculoos_test` du même
PostgreSQL :

```bash
mise exec -- bin/rails db:test:prepare test
```

La CI (`.github/workflows/ci.yml`) les lance sur PostgreSQL 19 à chaque pull
request.

## Configuration PostgreSQL (Docker)

Le projet attend PostgreSQL sur `localhost:5432` avec les credentials suivants :
- **Username:** rails
- **Password:** devpassword

Si vous utilisez Docker :
```bash
docker run -d \
  --name postgres-stopspeculoos \
  -e POSTGRES_USER=rails \
  -e POSTGRES_PASSWORD=devpassword \
  -p 5432:5432 \
  postgres:19
```

## Documentation

Pour les développeurs, consultez [DEVELOPMENT.md](DEVELOPMENT.md) qui contient :
- Architecture détaillée des modèles
- Workflow d'authentification
- État d'avancement du projet
- Décisions techniques
- Prochaines étapes

## État du Projet

**Version actuelle:** Alpha (en développement)

✅ **Complété:**
- Système d'authentification avec activation par email
- Modèles de données (User, Restaurant, Visit, Reaction)
- i18n (FR/EN)
- Templates d'emails
- Fiche restaurant, visites, photos et réactions, modération des visites et des restaurants
- Page des règles du match

🚧 **En cours:**
- Interface restaurants et carte interactive

## Licence

Copyright © 2026 Pierre Yager. Tous droits réservés : le code est publié pour
consultation et contribution uniquement, sans licence libre. Voir
[LICENSE](LICENSE).

- Contribuer : [CONTRIBUTING.md](CONTRIBUTING.md) (issues et pull requests
  GitHub uniquement, avec cession de droits sur les contributions).
- Signaler une faille : [SECURITY.md](SECURITY.md) (en privé, via les GitHub
  Security Advisories).

## Contact

- Questions, idées et bugs : les [issues GitHub](https://github.com/zedalaye/stop-speculoos/issues).
- Faille de sécurité : ne pas ouvrir d'issue publique, suivre [SECURITY.md](SECURITY.md).
