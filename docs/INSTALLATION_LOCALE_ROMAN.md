# Roman 2.0 en local (Mac) : pas à pas

Ce guide installe sur votre machine l'application telle qu'elle est sur `master` et en production
(Heroku), avec les mêmes livres déjà traités :
- le pipeline (import de PDF, découpage, embeddings, résumés, Knowledge Graph) ;
- le chatbot RAG + GraphRAG ;
- l'écran `/pipeline` et les pages de lecture d'un livre (graphe, chapitres et résumés), réservés aux administrateurs.

**Durée :** 20 à 30 minutes. **Coût :** aucun appel IA payant n'est nécessaire. Les livres déjà traités
sont importés depuis un fichier d'export, et non retraités.

> Ubuntu, Debian ou WSL : mêmes étapes, avec les commandes indiquées en [annexe](#annexe--ubuntu-debian-wsl).

---

## 1. Mettre à jour le code

```bash
cd <dossier-du-projet>/Roman20
git switch master
git pull origin master
rbenv install -s 3.3.5        # version du projet (.ruby-version) ; ne fait rien si déjà installée
bundle install
```

---

## 2. Vérifier PostgreSQL : version 15 ou plus obligatoire

```bash
brew services list | grep postgres     # quelle version tourne (« started »)
psql -d postgres -c "SHOW server_version;"
psql --version                         # le client psql doit être de la MÊME version majeure
```

| Version du serveur | Suite |
|---|---|
| 17 ou 18 | étape 3A |
| 15 ou 16 | étape 3B (pgvector à compiler) |
| 14 ou moins | installer une version récente (ci-dessous) : le schéma utilise `NULLS NOT DISTINCT`, qui n'existe qu'à partir de PostgreSQL 15 |

**Installer PostgreSQL 17 :**

```bash
brew services stop postgresql@14          # adapter au numéro affiché
brew install postgresql@17
brew services start postgresql@17
echo 'export PATH="$(brew --prefix postgresql@17)/bin:$PATH"' >> ~/.zshrc
exec zsh
createdb "$USER" 2>/dev/null; psql -d postgres -c "SHOW server_version;"   # 17.x
```

Les bases de vos autres projets restent dans l'ancienne version : elles ne sont pas supprimées.
Recréez-les dans la nouvelle version au besoin (`rails db:create db:migrate`).

> **Piège fréquent : `psql` absent du PATH ou d'une autre version que le serveur.**
> Rails utilise `psql` pour charger `db/structure.sql`. Si `which psql` ne trouve rien, ou si
> `psql --version` diffère du serveur, ajoutez la ligne `export PATH=…` ci-dessus avec **votre** numéro
> de version.

---

## 3. Installer pgvector

pgvector est l'extension PostgreSQL qui stocke et compare les vecteurs (embeddings). Sans elle, le
schéma ne se charge pas.

### 3A. PostgreSQL 17 ou 18 (Homebrew)

```bash
brew install pgvector
brew services restart postgresql@17      # ou @18
```

### 3B. PostgreSQL 15 ou 16 : compilation

La formule Homebrew ne vise que PostgreSQL 17 et 18 : il faut donc compiler.

```bash
cd /tmp
git clone --branch v0.8.0 https://github.com/pgvector/pgvector.git
cd pgvector
make PG_CONFIG="$(brew --prefix postgresql@15)/bin/pg_config"          # ou @16
make install PG_CONFIG="$(brew --prefix postgresql@15)/bin/pg_config"
brew services restart postgresql@15
cd -
```

### Vérification, quelle que soit la version

```bash
psql -d postgres -c "CREATE EXTENSION IF NOT EXISTS vector; SELECT extversion FROM pg_extension WHERE extname='vector';"
psql -d postgres -c "DROP EXTENSION vector;"
```

La version affichée doit être **0.8.0 ou plus**.

---

## 4. Clé OpenAI (facultative)

La clé n'est utile que pour poser de **nouvelles** questions ou traiter un nouveau PDF. La navigation,
le graphe et les réponses déjà conservées fonctionnent sans elle.

```bash
echo "OPENAI_API_KEY=sk-..." > .env
chmod 600 .env       # .env est ignoré par git : ne jamais le commiter
```

Seule cette variable est utilisée. Toute la configuration IA (modèles, tarifs, budget, cache des
réponses) est dans `config/roman_ai.yml`.

---

## 5. Créer la base et importer les livres

> ⚠️ Cette étape **supprime** votre base locale `roman20_development`. Arrêtez d'abord
> `bin/rails server` et `rails console` s'ils tournent.

```bash
bin/rails db:drop db:create db:schema:load
bin/rails db:seed
```

- `db:schema:load` charge `db/structure.sql`, y compris les 46 gardes PostgreSQL.
- `db:seed` crée les comptes de démo, les livres et les prédicats du graphe.

**Les livres traités ne sont pas dans le dépôt.** Celui-ci est public, et certaines traductions (par exemple
*Alice au pays des merveilles*) peuvent être protégées par le droit d'auteur. Thierry vous partage les
fichiers `*.roman.json.gz` en privé. Importez-les ensuite avec le **module d'import** (page Transferts) :

1. Lancez `bin/rails server`.
2. Connectez-vous sur http://localhost:3000 avec le compte administrateur local `emma@example.com` /
   `password456`. Il est créé par `db:seed` et ne vaut qu'en local.
3. Ouvrez **Transferts** dans la barre latérale (`/transfers`).
4. Dans « Importer », déposez un fichier, puis recommencez pour chacun des autres.

L'import se fait en arrière-plan, avec un suivi en direct sur la page. Il copie un livre déjà traité, sans
appel IA : 0 $, de quelques secondes à une minute par livre. Le bilan s'affiche dans l'historique des imports,
par exemple « Import complet : 523 entités, 507 relations, 30 fiches personnages ».

Sans navigateur, la même chose en ligne de commande : déposez les fichiers dans `tmp/roman_exports/` (ignoré
par git), puis lancez `bin/rails roman:import_all`. Pour un seul fichier :
`bin/rails roman:import FILE=chemin/du/fichier.roman.json.gz ACTIVATE=1`.

**Purger sa base et recharger les livres.** Deux façons, selon ce que vous voulez garder :

- **Garder les comptes, ne vider que les livres** (conversations, explorations et scénarios de ces livres
  compris) : `bin/rails roman:purge_all_books` affiche le bilan sans rien supprimer ; ajoutez `CONFIRM=1` pour
  supprimer, et `EXCEPT=2,8` pour garder certains livres. Relancez ensuite `bin/rails roman:import_all`.
- **Tout remettre à zéro** (comptes de démo recréés) : les deux commandes du début de cette étape
  (`db:drop db:create db:schema:load`, puis `db:seed`), puis `bin/rails roman:import_all`.

Ne lancez jamais l'une ou l'autre sur Heroku sans l'accord de Thierry : la production a sa propre procédure.

**Mettre à jour un livre déjà importé.** Déposez le nouveau fichier dans `tmp/roman_exports/` et relancez
`bin/rails roman:import_all` : seul ce qui manque est ajouté. Par exemple, le registre des événements et les
embranchements de *Le Tour du monde* (nécessaires au What If) arrivent avec l'export au format 4 du 9 décembre
2026 ; avec un fichier antérieur, « Et si… ? » reste vide ou ne propose que des questions génériques.

**Construire le Backbone d'un livre sans le retraiter.** Le Backbone (fiches personnages, registre des
événements, embranchements du What If) se construit à partir du graphe déjà en base, sans relancer l'ingestion :
bouton « Construire le Backbone » sur la page du registre (`/books/ID/backbone`, administrateur), ou
`bin/rails roman:narrative BOOK_ID=ID`. Seules les couches manquantes sont construites ; les appels déjà faits
sont rejoués gratuitement. Payant pour un livre jamais traité (de quelques centimes à 1 $ selon sa longueur).

**Contenu importé :**
- texte, chapitres, chunks et embeddings, résumés en service, graphe actif ;
- le Narrative Backbone actif : fiches personnages (format 2), et registre des événements avec leurs
  participants et leurs citations (format 3, phase WI-1b), embranchements proposés par « Et si… ? » (format 4,
  depuis le 9 décembre 2026). Les anciens fichiers (formats 1 à 3) restent importables. Une base dont le code
  est plus ancien refuse un fichier plus récent : mettez d'abord votre code à jour (`git pull`, puis
  `bin/rails db:migrate`) ;
- la trace des appels IA d'origine. Ces appels servent de cache : un traitement identique ne sera jamais
  repayé.

**Ce qui n'est pas importé :**
- les dépenses (chaque base a son propre budget) ;
- les conversations ;
- les versions remplacées (anciens graphes, anciennes séries de résumés) ;
- le PDF source.

**Livre déjà présent dans la base d'arrivée.** L'import ne supprime ni ne modifie rien :
- même traitement : il ajoute seulement ce qui manque (résumés, backbone narratif), ou répond « déjà à jour » ;
- traitement plus récent (livre retraité depuis) : il importe la nouvelle version et la met en service ;
  l'ancienne reste en base, archivée, et les conversations des lecteurs sont conservées ;
- traitement plus ancien : il refuse.

**Page Transferts (administrateur, `/transfers`), autres fonctions,** en local comme sur Heroku :
- « Exporter » télécharge le fichier d'un livre traité : c'est ainsi que les fichiers à partager sont
  produits ;
- le volume de la base est comparé au plafond Heroku (1 Go ; variable `ROMAN_DATABASE_CAP_MB` pour un autre
  plan), avec pour chaque livre ce qui est en service et ce qui a été remplacé.

> **Les PDF sources (facultatif).** Ils ne servent qu'à reprendre ou retraiter un livre. Pour en
> rattacher un, déposez **le même fichier PDF** sur `/pipeline`. L'application le reconnaît (empreinte
> SHA-256) et le rattache sans aucun traitement payant.

---

## 6. Vérifier

```bash
bin/rails roman:integrity     # « OK : 46 triggers d'immutabilité actifs (ENABLE ALWAYS). »
bin/rails test                # 152 tests, 0 échec ; aucun appel IA (faux client)
bin/rails server
```

Connectez-vous sur http://localhost:3000 avec `lucas@example.com` / `password123`. Ces identifiants ne
valent qu'en local : ils sont différents en production. Ouvrez ensuite :
- la **Bibliothèque** ;
- **/pipeline** : livres, état de chaque étape, import d'un PDF ;
- la page d'un livre déjà traité : « Discuter avec Roman 2.0 » (chat RAG + KG), et pour un administrateur
  « Explorer le graphe » (avec la carte d'exploration), « Chapitres et résumés » et « Registre des
  événements » (relecture interne du Narrative Backbone, jamais montrée aux lecteurs).

Toute l'interface est en Rails (Hotwire, importmap) : Node n'est pas nécessaire.

---

## 7. Règles à connaître

- **`db/structure.sql` :** un `bin/rails db:migrate` local réécrit ce fichier avec **votre** version de
  `pg_dump`. Cela crée des différences parasites, et PostgreSQL 17 ou 18 ajoute des lignes `\restrict`
  que Heroku ne sait pas lire.
  - Ne commitez `structure.sql` **que si vous avez créé une migration**, après avoir relu le diff.
  - Sinon, annulez les changements : `git restore db/structure.sql`.
  - Ne retirez pas l'initializer `config/initializers/structure_dump.rb`. Il supprime les lignes
    `COMMENT ON EXTENSION` du fichier, qui font échouer le déploiement sur Heroku.
- **Évolution du schéma :** toujours par une **nouvelle** migration. Ne modifiez jamais une migration
  déjà appliquée.
- **Seeds :** `bin/rails db:seed` ne se lance que sur une base vide. Sur une base contenant un livre
  traité, il s'arrête volontairement.
- **Données immuables :**
  - les corpus scellés, graphes, résumés, backbones narratifs et réponses conservées sont protégés par
    46 triggers PostgreSQL ;
  - une erreur `roman: … interdit` est voulue : ne contournez pas ces protections ;
  - pour abandonner un graphe : `GraphVersion#discard!`.
- **Coûts :**
  - une nouvelle question coûte environ 0,002 $ (`gpt-4o-mini`) ; une question déjà résolue est
    resservie gratuitement (badge « réponse conservée ») ;
  - ne lancez jamais de retraitement de PDF sans en parler ;
  - estimez toujours d'abord : `bin/rails roman:estimate PDF="chemin.pdf"` (gratuit) ;
  - budget plafond en base : `bin/rails roman:budget:status`.
- **Narrative Backbone (payant, petit) :** `bin/rails roman:narrative BOOK_ID=…` construit les fiches
  personnages ; ajoutez `LAYERS=profiles,events` pour le registre des événements (0,10 à 0,20 $ pour le roman
  pilote). Rien n'est refait ni repayé si rien n'a changé. Contrôle gratuit du registre du pilote contre
  le jeu de référence relu à la main : `bin/rails roman:narrative_check BOOK_ID=…`.
- **Bandeau « corpus antérieur au pipeline actuel » sur le *Tour du monde* :** sans conséquence. **Ne
  lancez pas** de retraitement (payant) pour le faire disparaître.
- **Redémarrage :** après une modification de `config/roman_ai.yml` ou d'un initializer, lancez
  `bin/rails restart`.
- **Production (Heroku) :** ne lancez jamais `heroku run … db:seed`, `db:schema:load`, `db:reset` ni
  `db:prepare`. Ces commandes effacent ou rechargent la base en ligne. Les déploiements appliquent les
  migrations automatiquement (`release: bin/rails db:migrate` dans le `Procfile`).
- **PDF et couvertures :** le PDF source n'est **pas conservé**. Il sert le temps du traitement, puis il est
  supprimé : seuls son nom, son empreinte SHA-256 et le résultat des traitements restent en base. Une reprise
  part de la version de corpus. Pour retraiter avec un pipeline plus récent, il faut redéposer le PDF (ou
  `bin/rails roman:reprocess BOOK_ID=… PDF=chemin.pdf`). Les seuls fichiers gardés sont les couvertures
  extraites des PDF (service Active Storage `covers`) : disque local en développement, **Cloudinary** dès
  que `CLOUDINARY_URL` est défini (production Heroku, dont le disque est effacé à chaque redémarrage).
  Les PDF stockés par une version antérieure se suppriment avec `bin/rails roman:purge_pdfs` (bilan), puis
  `bin/rails roman:purge_pdfs CONFIRM=1`.
- **Note de stratégie du pipeline :** `docs/STRATEGIE_PIPELINE_RAG.md`.

---

## 8. Dépannage

| Message | Solution |
|---|---|
| `type "vector" does not exist` / `extension "vector" is not available` | pgvector n'est pas installé pour **votre** version de PostgreSQL : reprendre l'étape 3 (3B si vous êtes en 15 ou 16) |
| `syntax error at or near "NULLS"` | serveur PostgreSQL trop ancien : étape 2 |
| `failed to execute: psql` | `psql` est absent du PATH : ligne `export PATH=…` de l'étape 2 |
| `permission denied to create extension "vector"` | rôle PostgreSQL non super-utilisateur (surtout sous Linux) : voir l'annexe |
| `database "roman20_development" is being accessed by other users` | fermer `bin/rails server` et `rails console`, puis relancer |
| `Seeds interrompus : au moins un livre a un corpus Roman 2.0` | base déjà remplie : seeds inutiles |
| `Import refusé : prédicats absents` | lancer `bin/rails db:seed` sur une base vide |
| `Import refusé : ce PDF est déjà importé` | le livre est déjà là : rien à faire |
| `Aucun livre « … » dans cette base : préciser BOOK_ID` | titre absent de `books` : créer le livre ou ajouter `BOOK_ID=…` |
| `TRUNCATE refusé sur des tables protégées` | recréer la base : `bin/rails db:drop db:create db:schema:load` |
| `Budget IA atteint` (réponse 402) | `bin/rails roman:budget:status` ; voir avec Thierry |

---

## Annexe : Ubuntu, Debian, WSL

Toutes les étapes sont les mêmes, sauf les étapes 2 et 3 :

```bash
psql --version                                   # 15 ou plus
sudo apt install postgresql-<version>-pgvector   # ex. postgresql-18-pgvector (pgvector ≥ 0.8.1 pour PG 18)
sudo service postgresql restart
```

Si vous obtenez `permission denied to create extension`, votre rôle PostgreSQL n'est pas
super-utilisateur. En développement, le plus simple est :

```bash
sudo -u postgres psql -c "ALTER ROLE $USER SUPERUSER;"
```

Si vous avez oublié votre mot de passe `sudo` sous WSL, ouvrez PowerShell et lancez
`wsl -u root`, puis `passwd <votre_utilisateur>`. Le nom d'utilisateur s'obtient avec `ls /home`.
