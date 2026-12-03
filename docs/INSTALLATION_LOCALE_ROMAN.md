# Roman 2.0 : faire tourner la branche `feat/roman-pipeline-rag` en local

Ce guide vous permet d'avoir, sur votre machine, la même application et les mêmes livres que Thierry :
le pipeline (import de PDF, découpage, embeddings, résumés, Knowledge Graph), le chatbot RAG + GraphRAG,
la page Sandpit (graphe et chat) et l'écran Pipeline.

**Aucun appel IA payant n'est nécessaire pour l'installation.** Les livres déjà traités se copient
(fichier d'export ou image de base), au lieu d'être retraités.

Temps estimé : 20 à 30 minutes, dont l'essentiel pour PostgreSQL et pgvector.

---

## 1. Prérequis

| Outil | Version testée | Remarque |
|---|---|---|
| Ruby | 3.3.5 (`.ruby-version`) | comme le reste du projet |
| PostgreSQL | 15 (15.19 testé) | 15 ou plus |
| **pgvector** | 0.8.0 | extension PostgreSQL pour les vecteurs (embeddings) ; **obligatoire** |
| unaccent | fourni avec PostgreSQL | recherche plein texte sans accents |
| Node.js | 20 | **seulement** pour modifier l'interface Sandpit (`frontend/`) |
| Clé OpenAI | — | **seulement** pour poser des questions ou traiter un nouveau PDF |

---

## 2. Installer pgvector

Sans pgvector, le schéma ne se charge pas (erreur `type "vector" does not exist`).

### Étape 1 : vérifier si pgvector est déjà installé

```bash
ls "$(pg_config --sharedir)/extension" | grep '^vector'
```

Si la commande affiche des fichiers `vector…`, pgvector est installé pour **votre** PostgreSQL : passez
directement à l'étape 4.

### Étape 2 (macOS, Homebrew)

```bash
brew install pgvector
brew services restart postgresql@15
```

Relancez ensuite la commande de l'étape 1. Si elle n'affiche toujours rien, la formule Homebrew vise une
autre version de PostgreSQL que la vôtre (cas fréquent avec `postgresql@15`). Compilez alors pgvector
pour votre version :

```bash
cd /tmp
git clone --branch v0.8.0 https://github.com/pgvector/pgvector.git
cd pgvector
make PG_CONFIG="$(brew --prefix postgresql@15)/bin/pg_config"
make install PG_CONFIG="$(brew --prefix postgresql@15)/bin/pg_config"
brew services restart postgresql@15
```

### Étape 3 (Ubuntu, Debian ou WSL sous Windows)

```bash
sudo apt install postgresql-15-pgvector   # remplacer 15 par votre version de PostgreSQL
sudo service postgresql restart
```

### Étape 4 : vérifier

```bash
psql -d postgres -c "CREATE EXTENSION IF NOT EXISTS vector; SELECT extversion FROM pg_extension WHERE extname = 'vector';"
```

La commande doit afficher `0.8.0` ou plus. Vous pouvez ensuite retirer l'extension de cette base
d'essai avec `psql -d postgres -c "DROP EXTENSION vector;"`.

> **Linux, erreur `permission denied to create extension "vector"` :** votre rôle PostgreSQL n'est pas
> super-utilisateur. Le plus simple en développement :
> `sudo -u postgres psql -c "ALTER ROLE $USER SUPERUSER;"`

---

## 3. Récupérer la branche

```bash
git fetch origin
git switch feat/roman-pipeline-rag
bundle install
```

Clé OpenAI (facultative) : créez un fichier `.env` à la racine. Il est ignoré par git ; ne le commitez
jamais.

```bash
echo "OPENAI_API_KEY=sk-..." > .env
chmod 600 .env
```

Seule cette variable est utilisée. Toute la configuration IA (modèles, tarifs, budget, cache des
réponses) est dans `config/roman_ai.yml`.

---

## 4. Créer la base et copier les livres

Deux méthodes. **Méthode A recommandée** : une base propre, puis import des livres (quelques secondes,
0 $). **Méthode B** : une copie à l'identique de la base de Thierry, conversations comprises.

### Méthode A : base neuve + import des livres

> ⚠️ `db:drop` **supprime votre base locale** `roman20_development`. Si vous voulez garder vos données
> de test, lisez d'abord l'encadré « Garder ma base actuelle » ci-dessous.

```bash
bin/rails db:drop db:create db:schema:load   # schéma complet (db/structure.sql), dont les 34 gardes
bin/rails db:seed                            # comptes de démo, livres, prédicats du graphe
bin/rails roman:import FILE=db/roman_exports/le-tour-du-monde-en-quatre-vingts-jours.roman.json.gz ACTIVATE=1
```

L'import doit se terminer par une ligne de ce type :

```
Import terminé : {… :graph=>"finalized/active", :entities=>523, :relations=>507, :llm_calls=>729 …}
```

- **Contenu importé :** texte, chapitres, chunks et embeddings, résumés, graphe actif, et la trace des
  appels IA d'origine. Ces appels servent de cache : un traitement identique ne sera jamais repayé.
- **Ce qui n'est pas importé :** les dépenses (chaque base a son propre budget), les conversations,
  et le PDF source.

**Alice au pays des merveilles** n'est **pas** dans le dépôt : celui-ci est public, et cette traduction
française peut être protégée par le droit d'auteur. Thierry vous transmet le fichier
`alice-au-pays-des-merveilles.roman.json.gz` en privé (Drive, Slack…). Ensuite :

```bash
bin/rails roman:import FILE=~/Téléchargements/alice-au-pays-des-merveilles.roman.json.gz ACTIVATE=1
```

> **Garder ma base actuelle :** au lieu de `db:drop db:create db:schema:load`, lancez simplement
> `bin/rails db:migrate`. Les migrations `2026120220xxxx` ajoutent les tables Roman 2.0 sans toucher
> aux vôtres. Puis lancez `bin/rails db:seed` si les prédicats manquent, et `roman:import` comme
> ci-dessus. Le livre doit exister dans `books` avec **le même titre** ; sinon, précisez son id avec
> `BOOK_ID=…`.

### Méthode B : image complète de la base de Thierry

Cette méthode donne exactement les mêmes données, y compris les comptes de démo, les conversations
de test, les réponses conservées et le budget consommé.

Chez Thierry (fichier d'environ 10 Mo, à transmettre en privé : il contient des comptes et des
conversations) :

```bash
pg_dump -Fc --no-owner --no-privileges -d roman20_development -f roman20_image.dump
```

Chez vous :

```bash
bin/rails db:drop db:create
pg_restore --no-owner --no-privileges -d roman20_development roman20_image.dump
bin/rails db:migrate:status   # toutes les migrations doivent être « up »
```

Cette restauration a été testée : les gardes PostgreSQL sont recréées après le chargement des
données, sans erreur.

### Les PDF sources (facultatif)

Les PDF ne sont pas copiés. Ils ne servent qu'à **reprendre** ou **retraiter** un livre. Pour en
rattacher un : sur `/pipeline`, déposez **le même fichier PDF**. L'application le reconnaît
(empreinte SHA-256), répond « déjà traité » et le rattache, **sans aucun traitement payant**.

---

## 5. Vérifier

```bash
bin/rails roman:integrity   # « OK : 34 triggers d'immutabilité actifs (ENABLE ALWAYS). »
bin/rails test              # 152 tests, AUCUN appel API (faux client IA)
bin/rails server
```

Connectez-vous avec `lucas@example.com` / `password123` (seeds), puis ouvrez :

- http://localhost:3000/pipeline : livres, état de chaque étape, import d'un PDF ;
- http://localhost:3000/sandpit : chat, graphe avec carte d'exploration, chapitres et résumés.

L'interface Sandpit est déjà compilée dans `public/sandpit_assets/`. Node n'est utile que si vous
modifiez `frontend/` : `cd frontend && npm install && npm run build`.

---

## 6. À savoir avant de coder

- **Coûts :**
  - Poser une **nouvelle** question coûte environ 0,002 $ (OpenAI, `gpt-4o-mini`).
  - Une question déjà résolue sur le même livre est resservie gratuitement (cache partagé, badge
    « réponse conservée »).
  - Traiter un nouveau PDF coûte quelques centimes. Estimez toujours d'abord :
    `bin/rails roman:estimate PDF="chemin.pdf"` (gratuit).
  - Un budget plafond est appliqué en base : `bin/rails roman:budget:status`.
- **Données immuables :**
  - Les corpus scellés, graphes, résumés et réponses conservées sont protégés par 34 triggers
    PostgreSQL.
  - Un `UPDATE` ou un `DELETE` interdit lève une erreur : c'est voulu, ne pas contourner.
  - Pour abandonner un graphe : `GraphVersion#discard!`.
  - Toute évolution de schéma passe par une **nouvelle** migration.
- **Bandeau « corpus antérieur au pipeline actuel » sur le *Tour du monde* :** il est sans
  conséquence. Le texte est identique avec le nettoyage actuel. **Ne lancez pas** de retraitement
  (payant) pour le faire disparaître.
- **Redémarrage :** après une modification de `config/roman_ai.yml` ou d'un initializer, lancez
  `bin/rails restart`. La configuration n'est pas rechargée à chaud.
- **Note de stratégie du pipeline :** `docs/STRATEGIE_PIPELINE_RAG.md`.

---

## 7. Dépannage

| Message | Cause | Solution |
|---|---|---|
| `type "vector" does not exist` / `extension "vector" is not available` | pgvector absent pour votre version de PostgreSQL | section 2, étape 1, puis compiler si besoin |
| `permission denied to create extension` | rôle PostgreSQL non super-utilisateur (Linux) | `ALTER ROLE … SUPERUSER` (section 2) |
| `Seeds interrompus : au moins un livre a un corpus Roman 2.0` | les seeds suppriment les livres, ce que les gardes interdisent | normal sur une base déjà remplie ; seeds inutiles |
| `Import refusé : prédicats absents` | vocabulaire du graphe non chargé | `bin/rails db:seed` |
| `Import refusé : ce PDF est déjà importé` | le livre est déjà dans votre base | rien à faire |
| `Aucun livre « … » dans cette base : préciser BOOK_ID` | titre absent de `books` | créer le livre, ou `BOOK_ID=…` |
| `TRUNCATE refusé sur des tables protégées` | `db:truncate_all` / `db:seed:replant` | recréer la base : `db:drop db:create db:schema:load` |
| `Budget IA atteint` (réponse 402) | plafond du budget atteint | `bin/rails roman:budget:status` ; voir avec Thierry |
