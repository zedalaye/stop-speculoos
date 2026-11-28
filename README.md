# Stop aux Speculoos 🍪❌☕

Un mouvement ludique pour encourager les restaurants à servir le café avec une touche personnelle plutôt qu'un speculoos industriel.

## Concept

Stop aux Speculoos est une plateforme communautaire où les utilisateurs peuvent :

- 📍 Découvrir les restaurants sur une carte interactive
- ✅ Noter ce qui est servi avec le café (speculoos industriel ou alternative)
- 📸 Partager des photos de leurs expériences
- 💬 Laisser des commentaires
- 🗺️ Visualiser les restaurants avec un code couleur (vert = jamais de speculoos, rouge = toujours des speculoos)

## Technologies

- **Backend:** Ruby on Rails 8.1.4.1
- **Frontend:** Tailwind CSS v4, Stimulus, Turbo
- **Base de données:** PostgreSQL
- **Carte:** Leaflet.js (à venir)
- **API:** Google Places pour l'autocomplete d'adresses (à venir)
- **Emails:** Mailjet

## Prérequis

- Ruby 4.0.10 (géré via [mise](https://mise.jdx.dev/))
- PostgreSQL (accessible via Docker sur localhost:5432)
- Node.js (pour Tailwind)

## Installation

1. **Cloner le dépôt**
   ```bash
   git clone <repo-url>
   cd StopSpeculoos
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
   # Les emails utilisent letter_opener_web en dev (pas besoin de Mailjet)
   # Google Maps API sera nécessaire plus tard pour l'autocomplete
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
  postgres:16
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
- Upload de photos

🚧 **En cours:**
- Interface restaurants et carte interactive
- Système de visites et réactions
- Page manifeste
- Système de modération

## Licence

Copyright © 2026 Pierre Yager. Tous droits réservés : le code est publié pour
consultation et contribution uniquement, sans licence libre. Voir
[LICENSE](LICENSE).

- Contribuer : [CONTRIBUTING.md](CONTRIBUTING.md) (issues et pull requests
  GitHub uniquement, avec cession de droits sur les contributions).
- Signaler une faille : [SECURITY.md](SECURITY.md) (en privé, via les GitHub
  Security Advisories).

## Contact

[À définir]
