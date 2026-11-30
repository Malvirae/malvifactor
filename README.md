# MalviFactor

![Python](https://img.shields.io/badge/Python-3.12-3776AB?logo=python&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-0.115-009688?logo=fastapi&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-Android%20%26%20Web%20PWA-02569B?logo=flutter&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-16-4169E1?logo=postgresql&logoColor=white)
![Docker Compose](https://img.shields.io/badge/Docker%20Compose-Self--Hosted-2496ED?logo=docker&logoColor=white)

**MalviFactor** est un tracker nutritionnel et un moteur de calcul adaptatif de dépense énergétique (**TDEE**) **100 % auto-hébergé**, en français et en thème sombre, inspiré de l’approche scientifique et de l’ergonomie de **MacroFactor** — sans abonnement et avec une souveraineté totale sur vos données.

Disponible sur **Android (APK)** et **Web (PWA)**, il combine un journal alimentaire fluide, la base officielle **ANSES Ciqual**, **Open Food Facts**, un scanner de codes-barres haute vitesse, la lecture d’étiquettes par **Vision IA (Gemini)** avec fallback OCR hors-ligne, et un coaching calorique hebdomadaire entièrement transparent.

---

## Table des matières

- [1. Présentation & Philosophie](#1-présentation--philosophie)
- [2. Fonctionnalités détaillées](#2-fonctionnalités-détaillées)
- [3. Architecture & Stack technique](#3-architecture--stack-technique)
- [4. Installation & Auto-hébergement (Docker Compose)](#4-installation--auto-hébergement-docker-compose)
- [5. Installation & Configuration des clients (Web & Android)](#5-installation--configuration-des-clients-web--android)
- [6. Développement local, Tests & Mise à jour](#6-développement-local-tests--mise-à-jour)
- [7. Dépannage rapide (FAQ)](#7-dépannage-rapide-faq)

---

## 1. Présentation & Philosophie

- **Souveraineté des données :** vos repas, pesées, recettes et bilans restent dans votre propre base **PostgreSQL 16** auto-hébergée, sans revente ni cloud tiers obligatoire.
- **Calcul scientifique adaptatif :** contrairement aux calculateurs statiques qui figent vos besoins à vie, MalviFactor observe votre apport réel et l’évolution lissée de votre poids pour ajuster progressivement votre TDEE et vos 4 cibles (`kcal / Protéines / Lipides / Glucides`).
- **Ergonomie soignée au quotidien :** interface sombre pensée pour être rapide à une main (swipe 1:1 entre les jours et les semaines, panier multi-aliments, portions universelles, scan plein écran).

<!--
### Captures d'écran (espace réservé)
Remplacez les chemins ci-dessous lorsque vous ajoutez des captures dans `docs/screenshots/`.

| Tableau de bord | Journal quotidien | Stratégie & Check-in | Scanner & Étiquettes |
| :---: | :---: | :---: | :---: |
| ![Dashboard](docs/screenshots/dashboard.png) | ![Journal](docs/screenshots/journal.png) | ![Stratégie](docs/screenshots/strategy.png) | ![Scanner](docs/screenshots/scanner.png) |
-->

---

## 2. Fonctionnalités détaillées

### Tableau de bord & Analyses
- **Carrousel nutritionnel principal (swipe horizontal) :**
  - **Vue quotidienne :** anneau calorique central et barres macros (`Protéines`, `Lipides`, `Glucides`) avec bascule instantanée **`Consommé / Restant`**.
  - **Vue Nutrition hebdomadaire (`L → D`) :** barres journalières du lundi au dimanche, sélection d’un jour précis ou affichage du cumul / moyenne de la semaine.
- **Graphiques d’évolution détaillés :**
  - **Dépense énergétique (TDEE)**, **Poids tendance** (pesées brutes + courbe lissée), **Progression d’objectif** (avec estimation réaliste de date d’atteinte) et **Masse grasse (%)**.
  - **Deltas exacts multi-horizons :** `3J / 7J / 14J / 30J / 90J`.

### Journal alimentaire & Saisie rapide
- **Timeline horaire 24 h fluide à 1:1 :** glissement horizontal entre les jours (`PageView` avec préchargement silencieux et cache par date) et bandeau semaine `L M M J V S D` synchronisé au doigt sans scintillement de l’en-tête macro.
- **Actions rapides sur les repas :** panier multi-aliments (*Assiette*), sélection multiple pour copier / déplacer vers un créneau horaire ou copier vers plusieurs dates, ajouts libres (*Quick Add*).
- **Recherche catégorisée multi-sources :**
  - Table officielle française **ANSES Ciqual** (recherche floue insensible aux accents via `pg_trgm` + `unaccent`),
  - **Open Food Facts** (recherche en direct + mise en cache locale),
  - **Aliments personnalisés**, **Recettes**, **Historique** et **Habituels par tranche horaire**.
- **Système universel de Portions / Grammes :**
  - Extraction automatique des portions depuis Open Food Facts (`1 galette (10 g)`, `1 pot 125g`, `2 tranches (45 g)`, etc.).
  - Sélecteur **`Portions | Grammes (g)`** avec puces rapides (`0,5`, `1`, `1,5`, `2`, `3`), équivalence dynamique bidirectionnelle, édition à la volée et bouton **`+ Définir une portion`** disponible sur **tous** les aliments (Ciqual, Open Food Facts, personnalisés et ingrédients de recettes).
- **Recettes personnelles & partagées :** composition multi-ingrédients, prise en compte du poids brut ou d’un poids cuit personnalisé, calcul automatique des macros aux 100 g et par portion.

### Scanner de codes-barres & Lecture d’étiquettes IA
- **Scanner plein écran haute vitesse :**
  - Analyse **100 % du flux caméra** (sans zone de recadrage bloquante) pour lire sans effort les codes-barres géants ou verticaux (ex. produits Lidl) ainsi que les **EAN-8**.
  - Formats alimentaires ciblés (`EAN-13`, `EAN-8`, `UPC-A`, `UPC-E`, `Code128`, `ITF`) avec validation mathématique du chiffre de contrôle dès la **1re frame**.
  - Animation de **freeze frame** sans flash noir + verrouillage des 4 coins aux couleurs des jauges sur le code détecté, requête réseau en parallèle, bouton de zoom rapide (`1× / 1,5× / 2×`), flash, retour visuel tap-to-focus et saisie manuelle.
- **Lecture photo d’étiquettes nutritionnelles :**
  - Si un code-barres est inconnu, prise de photo légère (`1024 px`, JPEG 80 %) analysée côté serveur via **Google Gemini Vision** (`gemini-3.5-flash-lite` configurable, `thinkingLevel: "MINIMAL"`), capable de lire tableaux multi-colonnes, texte en ligne, emballages brillants ou multi-langues (priorité aux valeurs pour 100 g/100 ml, conversion kJ → kcal, exclusion saturés/sucres, extraction de la portion).
  - **Fallback OCR local hors-ligne (ML Kit)** avec regroupement spatial des lignes (`Y`/`X`) si la clé Gemini n’est pas configurée ou en l’absence de réseau.

### Moteur TDEE adaptatif & Coaching hebdomadaire
MalviFactor applique un algorithme transparent et auditable :
- **Estimation initiale (Onboarding en 6 étapes) :** formules **Katch-McArdle** (si `%` masse grasse renseigné) ou **Mifflin-St Jeor**, combinées au niveau d’activité quotidienne (NEAT) et au volume d’entraînement.
- **Poids tendance (EWMA journalière anti-pics) :** agrégation par jour calendaire local (`Europe/Paris`), facteur de lissage $\alpha = 0{,}1$ plafonné lors des trous de mesure ($\alpha_{\text{eff}} \le 0{,}35$), et Winsorisation douce des variations aberrantes ($\pm 1{,}2$ à $\pm 1{,}8\text{ kg}$) afin d’absorber la rétention d’eau.
- **Calcul quotidien du TDEE (fenêtre glissante 21 jours) :**
  - Démarrage progressif dès 5 jours valides (statuts explicites : `paused` / `updating` / `calibrated`).
  - Exclusion automatique de la journée en cours et des journées incomplètes (`< 50 %` de la cible calorique).
  - Cohérence calendaire stricte sur le fuseau `Europe/Paris`.
- **Check-in hebdomadaire & Coaching :**
  - Jour de check-in configurable + option **Check-In Early** disponible la veille (`J-1`), tout en réservant le badge de rappel `!` au jour prévu.
  - Recalcul cohérent des 4 cibles (`kcal / P / L / G` respectant $4P + 9L + 4G$), plafond de sécurité de **$\pm 150\text{ kcal}$ par check-in**, et mode **Maintien dynamique** avec zone de tolérance $\pm 0{,}5\text{ kg}$.
  - **Historisation immuable (`target_history`) :** un changement d’objectif ou un check-in s’applique à partir de sa date d’effet sans jamais réécrire les statistiques des semaines passées.

### Intégration Android
- **Google Health Connect :** synchronisation des pesées (poids en kg et masse grasse en `%`).
- **Mises à jour OTA :** vérification automatique des nouvelles **GitHub Releases** et téléchargement/installation directe de l’APK signé depuis l’application (**Plus → À propos & Mises à jour**).

---

## 3. Architecture & Stack technique

```mermaid
flowchart LR
    subgraph Clients
        A["App Android (Flutter APK)\n+ Health Connect + ML Kit"]
        W["Client Web (Flutter PWA)"]
    end

    N["Nginx Reverse Proxy\n:8085 -> :80\n/api/ & /docs"]
    B["Backend FastAPI\nPython 3.12 + Uvicorn\nSQLAlchemy Async"]
    DB[("PostgreSQL 16\npg_trgm + unaccent")]

    subgraph APIs Externes Optionnelles
        OFF["Open Food Facts API"]
        GEM["Google Gemini Vision API\n(gemini-3.5-flash-lite)"]
        CIQ["ANSES Ciqual\n(import CLI)"]
    end

    A -->|HTTPS / REST + JWT| N
    W -->|HTTPS / REST + JWT| N
    N --> B
    B --> DB
    B -.->|Scan & recherche produits| OFF
    B -.->|Analyse photo étiquette| GEM
    B -.->|Import initial table FR| CIQ
```

### Stack & Versions principales

| Couche | Technologies (versions du dépôt) |
| :--- | :--- |
| **Backend** | Python `3.12-slim`, FastAPI `0.115.6`, Uvicorn `0.34.0`, SQLAlchemy `2.0.36` (async), `asyncpg` `0.30.0`, Pydantic `2.10.4`, `pydantic-settings` `2.7.1`, `httpx` `0.28.1`, `argon2-cffi` `23.1.0`, `PyJWT` `2.10.1`, `openpyxl` `3.1.5`, `python-multipart` |
| **Base de données** | PostgreSQL `16-alpine` (extensions `pg_trgm` et `unaccent`) |
| **Reverse Proxy** | Nginx (`nginx:alpine`) |
| **Frontend** | Flutter / Dart (`>=3.5.0 <4.0.0`), Riverpod `^2.6.1`, GoRouter `^14.6.3`, Dio `^5.7.0`, `fl_chart` `^0.70.2`, `mobile_scanner` `^6.0.2`, `google_mlkit_text_recognition` `^0.14.0`, `health` `^12.1.0`, `image_picker` `^1.1.2`, `flutter_secure_storage` `^9.2.2` |

### Arborescence résumée

```text
MalviFactor/
├── backend/
│   ├── app/
│   │   ├── api/v1/          # Endpoints REST (auth, profile, foods, recipes, logs, weights, checkins, dashboard)
│   │   ├── core/            # Config env, DB async, sécurité JWT/Argon2, fuseau Europe/Paris
│   │   ├── models/          # Modèles SQLAlchemy (User, UserProfile, Food, Recipe, FoodLog, WeightLog, TargetHistory...)
│   │   ├── schemas/         # Schémas Pydantic v2
│   │   ├── services/        # tdee_engine, tdee_math, openfoodfacts, ciqual_importer, serving_parser, label_vision_service
│   │   ├── cli.py           # CLI administration (create-user, update-user, list-users, import-ciqual)
│   │   └── main.py          # Point d'entrée FastAPI, migrations idempotentes & backfills au démarrage
│   ├── tests/               # Tests unitaires Python (unittest)
│   ├── Dockerfile
│   └── requirements.txt
├── frontend/
│   ├── lib/
│   │   ├── core/            # Configuration serveur, Dio/AuthInterceptor, GoRouter, Health Connect, OCR, OTA, thème
│   │   ├── features/        # auth, onboarding, dashboard, journal, food_logger, recipes, strategy, analytics, profile, more
│   │   └── shared/          # Composants réutilisables (anneaux macros, logo...)
│   ├── test/                # Tests unitaires Flutter/Dart
│   └── pubspec.yaml
├── nginx/
│   └── default.conf         # Configuration Nginx (/api/, /docs, /openapi.json, client_max_body_size 10M)
├── compose.yaml             # Stack Docker Compose (db + backend + nginx)
└── .env.example             # Modèle de configuration d'environnement
```

---

## 4. Installation & Auto-hébergement (Docker Compose)

### 4.1 Prérequis
- **Docker** et **Docker Compose** (v2) installés sur un serveur Linux, NAS, VPS ou Raspberry Pi (compatible Dockge / Portainer).
- Un **nom de domaine** avec **reverse proxy HTTPS** (Nginx Proxy Manager, Caddy, Traefik ou Cloudflare Tunnel) — indispensable pour installer la PWA Web et fortement recommandé pour l’application Android.
- *(Optionnel)* Une **clé API Google AI Studio** gratuite ([aistudio.google.com](https://aistudio.google.com/)) pour activer la lecture d’étiquettes nutritionnelles par Vision IA (`gemini-3.5-flash-lite`). Sans cette clé, l’application fonctionne normalement et bascule automatiquement sur l’OCR local ML Kit.

### 4.2 Récupération du projet

```bash
git clone https://github.com/Malvirae/malvifactor.git
cd malvifactor
cp .env.example .env
```

### 4.3 Configuration (`.env`)

Générez une clé JWT aléatoire robuste :

```bash
openssl rand -hex 32
```

Puis éditez `.env` en vous référant au tableau complet des variables utilisées par `compose.yaml` et `backend/app/core/config.py` :

| Variable | Obligatoire | Valeur par défaut | Description |
| :--- | :---: | :--- | :--- |
| `APP_PORT` | Non | `8085` | Port HTTP exposé sur l’hôte par le conteneur `nginx` (`APP_PORT:80`). |
| `POSTGRES_USER` | Non | `malvifactor` | Utilisateur PostgreSQL. |
| `POSTGRES_PASSWORD` | **Oui** | `malvifactor` | Mot de passe PostgreSQL (**à changer impérativement**). |
| `POSTGRES_DB` | Non | `malvifactor` | Nom de la base de données PostgreSQL. |
| `SECRET_KEY` | **Oui** | *(exemple non sûr)* | Clé secrète de signature JWT (**à générer avec `openssl rand -hex 32`**). |
| `ACCESS_TOKEN_EXPIRE_MINUTES` | Non | `60` | Durée de validité d’un token d’accès JWT (en minutes). |
| `REFRESH_TOKEN_EXPIRE_DAYS` | Non | `90` | Durée de validité d’un refresh token (en jours). |
| `CORS_ORIGINS` | Non | `*` | Origines autorisées séparées par des virgules (ex. `https://malvifactor.example.com`). |
| `ENVIRONMENT` | Non | `production` | Environnement applicatif (`production` ou `development`). |
| `GEMINI_API_KEY` | Non | *(vide)* | Clé API Google Gemini pour `POST /api/v1/foods/parse-label`. Si vide, renvoie HTTP `503` (`vision_not_configured`) et le client utilise l’OCR local. |
| `GEMINI_VISION_MODEL` | Non | `gemini-3.5-flash-lite` | Modèle Gemini Vision utilisé pour analyser les étiquettes nutritionnelles. |
| `TZ` | Non | `Europe/Paris` | Définie dans `compose.yaml` et `backend/Dockerfile` pour aligner les journées sur votre fuseau local. |

> **Note :** `DATABASE_URL` est assemblée automatiquement dans `compose.yaml` à partir de `POSTGRES_USER`, `POSTGRES_PASSWORD` et `POSTGRES_DB`.

### 4.4 Démarrage de la stack & Initialisation

1. **Construire et démarrer les conteneurs :**
   ```bash
   docker compose up -d --build
   ```
   Au démarrage, `backend/app/main.py` crée automatiquement toutes les tables PostgreSQL, active les extensions `pg_trgm` et `unaccent`, applique les migrations `ALTER TABLE` idempotentes et crée les index.

2. **Créer un compte utilisateur (CLI) :**
   L’inscription publique n’est pas ouverte ; créez vos comptes directement via la CLI :
   ```bash
   docker compose exec backend python -m app.cli create-user \
     --email alice@example.com \
     --username alice \
     --display-name "Alice" \
     --password "CHANGE_ME_PASSWORD"
   ```
   Autres commandes CLI utiles :
   ```bash
   # Lister les comptes
   docker compose exec backend python -m app.cli list-users

   # Modifier un mot de passe ou désactiver un compte
   docker compose exec backend python -m app.cli update-user \
     --email alice@example.com --password "NOUVEAU_MOT_DE_PASSE"
   ```

3. **Importer la table alimentaire officielle ANSES Ciqual :**
   ```bash
   docker compose exec backend python -m app.cli import-ciqual
   ```
   La commande télécharge automatiquement le fichier `.xlsx` officiel sur *Recherche Data Gouv* et importe ~3 000 aliments français de manière idempotente (vous pouvez aussi passer `--file /chemin/ciqual.xlsx` pour un fichier local).

### 4.5 Vérification

```bash
# Test de l'API et de la connexion PostgreSQL
curl http://localhost:8085/api/health
# Réponse attendue : {"status":"ok","database":"connected"}

# Consulter les logs du backend
docker compose logs -f backend

# Vérifier le fuseau horaire dans le conteneur backend
docker compose exec backend date
```

La documentation interactive OpenAPI est disponible sur `http://localhost:8085/docs` (et le schéma brut sur `/openapi.json`).

### 4.6 Reverse Proxy & HTTPS

Placez votre reverse proxy HTTPS (Nginx Proxy Manager, Traefik, Caddy ou Cloudflare Tunnel) devant `http://<votre-serveur>:8085` (ex. `https://malvifactor.example.com`) :

- **Taille maximale d’upload :** autorisez au moins `10M` (`client_max_body_size 10M;`) pour les photos d’étiquettes envoyées à `/api/v1/foods/parse-label` (déjà configuré dans `nginx/default.conf`, pensez à l’aligner aussi sur votre proxy frontal).
- **En-têtes transmis :** conservez `Host`, `X-Real-IP`, `X-Forwarded-For` et `X-Forwarded-Proto`.

Exemple de bloc Nginx frontal :

```nginx
server {
    listen 443 ssl http2;
    server_name malvifactor.example.com;

    client_max_body_size 10M;

    location / {
        proxy_pass http://127.0.0.1:8085;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

---

## 5. Installation & Configuration des clients (Web & Android)

### 5.1 Application Android (APK)

1. **Téléchargement :** récupérez le dernier fichier `app-release.apk` depuis les [GitHub Releases](https://github.com/Malvirae/malvifactor/releases) et installez-le sur votre téléphone Android.
2. **Connexion à votre propre serveur (sans recompiler) :**
   L’URL du serveur est configurable **directement dans l’application** (stockée dans le stockage sécurisé local) :
   - Sur l’**écran de connexion**, dépliez la section serveur et saisissez l’URL de votre instance (ex. `https://malvifactor.example.com`), puis connectez-vous avec le compte créé via la CLI.
   - Une fois connecté, vous pouvez la modifier et tester `/api/health` (latence + statut PostgreSQL) à tout moment dans **Plus → Réseau & Serveur**.
3. **Compilation personnalisée (optionnel) :**
   Si vous souhaitez distribuer un APK pré-configuré par défaut sur votre propre domaine, modifiez `_productionServerUrl` dans `frontend/lib/core/config/server_config_provider.dart` avant de lancer `flutter build apk --release` (et, si vous utilisez un fork privé pour l’OTA, passez `--dart-define=GITHUB_OTA_TOKEN=...`).
4. **Activer Google Health Connect (optionnel) :**
   - Assurez-vous que **Health Connect** est actif sur votre appareil Android (intégré à partir d’Android 14, ou via le Play Store sur Android ≤ 13).
   - Dans MalviFactor, ouvrez **Plus → Health Connect**, accordez les permissions de lecture (**Poids** et **Masse grasse**) et lancez une première synchronisation.

### 5.2 Client Web (PWA)

En production, le client Flutter Web détecte automatiquement son serveur API via `Uri.base.origin` (le même domaine que celui qui héberge l’interface Web).

1. Compilez le bundle Web :
   ```bash
   cd frontend
   flutter build web --release --pwa-strategy=none --no-wasm-dry-run
   ```
2. Servez le dossier `frontend/build/web/` sur le même domaine que l’API en montant ce dossier dans le conteneur `nginx` (ex. `- ./frontend/build/web:/usr/share/nginx/html:ro` dans `compose.yaml`) et en remplaçant le bloc `location /` de `nginx/default.conf` par :
   ```nginx
   location / {
       root /usr/share/nginx/html;
       index index.html;
       try_files $uri $uri/ /index.html;
   }
   ```
   Les requêtes `/api/...` sont alors automatiquement routées vers FastAPI sans configuration CORS supplémentaire.

---

## 6. Développement local, Tests & Mise à jour

### 6.1 Backend en local & Tests unitaires

```bash
cd backend
python -m venv .venv
# Linux/macOS : source .venv/bin/activate
# Windows PowerShell : .\.venv\Scripts\Activate.ps1
pip install -r requirements.txt

# Lancer l'API en mode rechargement à chaud
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

Exécuter la vérification syntaxique et la suite de tests unitaires (moteur TDEE, parser de portions Open Food Facts, service Vision IA Gemini) :

```bash
python -m compileall -q backend/app
python -m unittest discover -s backend/tests -v
```

### 6.2 Frontend Flutter, Tests & Compilations release

```bash
cd frontend
flutter pub get

# Analyse statique & tests unitaires (checksum codes-barres, projection corners)
flutter analyze --no-pub
flutter test test/barcode_scanner_utils_test.dart

# Compilation Android APK release (JDK 17 requis)
flutter build apk --release

# Compilation Web release
flutter build web --release --pwa-strategy=none --no-wasm-dry-run
```

### 6.3 Mettre à jour une instance Docker existante

```bash
cd malvifactor
git pull origin main
docker compose up -d --build
```

Les migrations de schéma étant idempotentes au démarrage du backend, vos données PostgreSQL dans `./data/postgres` sont préservées.

### 6.4 Sauvegarde & Restauration PostgreSQL

```bash
# Sauvegarde complète (fichier SQL daté)
docker compose exec -T db pg_dump -U "${POSTGRES_USER:-malvifactor}" "${POSTGRES_DB:-malvifactor}" > "backup_$(date +%Y%m%d_%H%M).sql"

# Restauration depuis une sauvegarde
cat backup_YYYYMMDD_HHMM.sql | docker compose exec -T db psql -U "${POSTGRES_USER:-malvifactor}" -d "${POSTGRES_DB:-malvifactor}"
```

---

## 7. Dépannage rapide (FAQ)

- **Le scan d’étiquette bascule sur l’OCR local hors-ligne :** vérifiez que `GEMINI_API_KEY` est bien renseignée dans `.env`, transmise dans `compose.yaml` (`environment:`), puis recréez le conteneur backend avec `docker compose up -d backend`.
- **Erreur HTTP `413` lors de l’envoi d’une photo d’étiquette :** augmentez `client_max_body_size` (ex. `10M`) sur votre reverse proxy frontal (Nginx, Nginx Proxy Manager, etc.) en plus de `nginx/default.conf`.
- **Décalage d’une journée après minuit :** vérifiez que `TZ=Europe/Paris` (ou votre fuseau local) est bien actif dans le conteneur backend (`docker compose exec backend date`).
- **Health Connect ne remonte aucune pesée :** ouvrez l’application système **Health Connect** sur Android, vérifiez que MalviFactor dispose des permissions de lecture sur *Poids* et *Masse grasse*, et que votre balance / app santé écrit bien dans Health Connect.
