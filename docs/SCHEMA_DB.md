# Roman 2.0 : schéma de la base de données

Ce document décrit les **29 tables métier** de la base PostgreSQL de Roman 2.0 : le rôle de chaque table, ses colonnes importantes, ses liens et les règles que la base fait respecter.

- **Source** : la base `roman20_development`, relevée le 04/12/2026, dernière migration `20261203130424`. Le schéma de référence est [db/structure.sql](../db/structure.sql).
- **Extensions PostgreSQL** : `vector` 0.8.0 (pgvector, pour les embeddings), `unaccent` (recherche sans accents) et `plpgsql` (triggers).
- **Tables techniques exclues** : `schema_migrations`, `ar_internal_metadata`, `active_storage_*` (fichiers PDF joints), `solid_queue_*` (file de jobs), `solid_cache_entries` et `solid_cable_messages`.

---

## 1. Vue d'ensemble

Les tables se répartissent en 8 domaines :

| Domaine | Tables | Rôle |
|---|---|---|
| **A. Catalogue** | `authors`, `books`, `genres`, `book_genres` | Les livres proposés et leurs métadonnées |
| **B. Utilisateurs** | `users`, `users_books` | Comptes (Devise) et bibliothèque personnelle |
| **C. Corpus (RAG)** | `corpus_versions`, `chapters`, `chunks`, `corpus_summaries` | Texte du livre découpé, vectorisé et résumé |
| **D. Graphe de connaissances (KG)** | `graph_versions`, `predicates`, `entities`, `entity_aliases`, `entity_mentions`, `relations`, `relation_evidences`, `chunk_extractions` | Personnages, lieux et faits extraits du texte, chacun avec sa preuve |
| **D2. Narrative Backbone** | `narrative_backbones`, `character_profiles` | Structure narrative construite sur le graphe : fiches personnages (WI-1a), puis événements, causalités et arcs |
| **E. Pipeline et traçabilité IA** | `pipeline_runs`, `llm_calls` | Exécutions du pipeline et appels API bruts |
| **F. Budget IA** | `ai_budgets`, `ai_spend_entries` | Plafond de dépense et comptabilité des appels |
| **G. Conversation et lecture** | `chats`, `messages`, `message_sources`, `answer_records`, `answer_record_uses`, `exploration_events`, `artefacts` | Chatbot, sources citées, cache de réponses et exploration du graphe |

```mermaid
erDiagram
    authors ||--o{ books : "écrit"
    books ||--o{ book_genres : ""
    genres ||--o{ book_genres : ""
    users ||--o{ users_books : ""
    books ||--o{ users_books : ""

    books ||--o{ corpus_versions : "versions du texte"
    corpus_versions ||--o{ chapters : ""
    corpus_versions ||--o{ chunks : ""
    chapters ||--o{ chunks : ""
    chunks ||--o{ chunks : "parent (macro > méso > micro)"
    corpus_versions ||--o{ corpus_summaries : ""

    corpus_versions ||--o{ pipeline_runs : ""
    pipeline_runs ||--o{ llm_calls : ""
    corpus_versions ||--o{ graph_versions : ""
    pipeline_runs ||--o| graph_versions : "graph_build"

    graph_versions ||--o{ chunk_extractions : ""
    chunks ||--o{ chunk_extractions : "micro"
    graph_versions ||--o{ entities : ""
    graph_versions ||--o{ narrative_backbones : ""
    narrative_backbones ||--o{ character_profiles : ""
    entities ||--o{ character_profiles : ""
    entities ||--o{ entity_aliases : ""
    entities ||--o{ entity_mentions : ""
    predicates ||--o{ relations : ""
    entities ||--o{ relations : "sujet / objet"
    relations ||--o{ relation_evidences : "preuves"
    chunk_extractions ||--o{ entity_mentions : "provenance"
    chunk_extractions ||--o{ relation_evidences : "provenance"

    ai_budgets ||--o{ ai_spend_entries : ""
    llm_calls ||--o{ ai_spend_entries : ""

    users ||--o{ chats : ""
    books ||--o{ chats : ""
    chats ||--o{ messages : ""
    messages ||--o{ message_sources : ""
    message_sources }o--o| chunks : ""
    message_sources }o--o| relations : ""
    message_sources }o--o| corpus_summaries : ""
    answer_records ||--o{ answer_record_uses : ""
    messages ||--o| answer_record_uses : ""
    users ||--o{ exploration_events : ""
```

### Le cycle de vie d'un livre

1. **Ingestion** (`pipeline_runs.kind = 'ingestion'`) : le PDF devient une `corpus_version`. Le texte est découpé en `chapters` et en `chunks`, puis les micro-chunks reçoivent un embedding. La version est ensuite **scellée** (`sealed`).
2. **Résumés** (`kind = 'summarization'`) : un résumé par chapitre, un par chunk macro et un synopsis du livre (`corpus_summaries`).
3. **Construction du graphe** (`kind = 'graph_build'`) : une `graph_version` est créée et chaque micro-chunk passe par une `chunk_extraction` (appel LLM). Les résultats sont consolidés en `entities` et `relations`, chacune avec ses preuves. Le graphe est ensuite **finalisé**, puis **activé** pour le livre.
4. **Lecture** : le chatbot répond à partir des chunks, des relations et des résumés de la version active. Chaque source utilisée est tracée dans `message_sources`.

---

## 2. Principes de conception transverses

Ces règles valent pour plusieurs tables. Il faut les connaître avant d'écrire dans la base.

- **Versionnement immuable.** Une `corpus_version` scellée et une `graph_version` finalisée sont **gelées**. Des triggers PostgreSQL `roman_guard_*` refusent toute modification de la version et de ses tables filles (`chapters`, `chunks`, `entities`, `relations`…). Côté Rails, le concern `LockedWithParentVersion` passe ces enregistrements en lecture seule. Pour corriger, on crée une **nouvelle version** ; on ne modifie jamais l'ancienne.
- **TRUNCATE interdit** sur toutes les tables versionnées ou comptables (trigger `roman_forbid_truncate`).
- **Clés étrangères composites.** De nombreuses clés étrangères portent aussi `corpus_version_id` ou `graph_version_id`, par exemple `chunks (corpus_version_id, chapter_id) → chapters (corpus_version_id, id)`. La base garantit ainsi qu'on ne mélange jamais des données de deux versions différentes.
- **Insertion seule.** `corpus_summaries`, `exploration_events` et, une fois réglées, les `ai_spend_entries` ne sont jamais modifiées. Une correction prend la forme d'une nouvelle ligne.
- **Valeurs énumérées en `CHECK`.** Les statuts et les types sont des `varchar` contrôlés par des contraintes `CHECK`, pas des enums PostgreSQL. Les listes ci-dessous reprennent ces contraintes.
- **Empreintes SHA-256.** Les prompts, les requêtes, les réponses et les fichiers sources sont identifiés par une empreinte (`*_sha256`, 64 caractères hexadécimaux) pour garantir la reproductibilité.
- **Embeddings.** Les vecteurs font 1536 dimensions (`text-embedding-3-small`). Ils sont stockés dans `chunks`, `corpus_summaries` et `answer_records`, avec un index HNSW en similarité cosinus.

---

## 3. Description des tables

> La colonne « Lignes » donne le volume dans `roman20_development` au 04/12/2026, à titre indicatif.

### A. Catalogue

#### `authors` (2 lignes)
Auteurs des livres du catalogue.
- Colonnes : `first_name`, `last_name`, `bio`.
- Un auteur a plusieurs `books`.

#### `books` (3 lignes)
Livre du catalogue : c'est le point d'entrée de toutes les autres données.
- Colonnes : `title`, `description`, `awards`, `publication_year`, `page_number`, `image` (couverture), `author_id` (obligatoire).
- Contenu actuel : *Le Tour du monde en quatre-vingts jours* (id 2), *Alice au pays des merveilles* (id 3), *De l'autre côté du miroir* (id 4).
- Un livre qui possède un corpus **ne peut pas être supprimé** (`restrict_with_error`).
- Il a au plus **un graphe actif** (`active_graph_version`).

#### `genres` (4 lignes)
Référentiel des genres : Aventure, Fantastique, Classique, Jeunesse.

#### `book_genres` (5 lignes)
Table de liaison plusieurs-à-plusieurs entre `books` et `genres`.

### B. Utilisateurs

#### `users` (2 lignes)
Comptes lecteurs, gérés par **Devise**.
- Colonnes : `email` (unique), `encrypted_password`, colonnes de réinitialisation du mot de passe, `first_name`, `last_name`, `language`.

#### `users_books` (6 lignes)
Bibliothèque personnelle : les livres qu'un lecteur a ajoutés. C'est une liaison plusieurs-à-plusieurs entre `users` et `books`.

### C. Corpus (RAG)

#### `corpus_versions` (4 lignes)
Une **version du texte d'un livre** : un import de PDF, avec le texte extrait, le découpage et les embeddings.
- Cycle de vie (`status`) : `importing` → `chunking` → `embedding` → `sealed` (ou `failed`).
- Colonnes clés :
  - `version` : numéro, unique par livre et commençant à 1 ;
  - `source_filename`, `source_sha256` : le PDF d'origine ;
  - `content` : le texte complet nettoyé ;
  - `language` ;
  - `extractor_version`, `cleaning_version`, `chunker_version` : versions du code qui a produit le corpus ;
  - `embedding_provider`, `embedding_model`, `embedding_dimensions` ;
  - `sealed_at` ;
  - `pipeline_run_id` : le run d'ingestion qui l'a produite.
- Règles :
  - une version `sealed` doit avoir un texte, un modèle d'embedding et une date de scellement ;
  - une version `failed` doit avoir un `error_message` ;
  - le PDF est joint par Active Storage (`has_one_attached :pdf`).

#### `chapters` (77 lignes)
Chapitres d'une version de corpus.
- Colonnes : `position` (unique par version), `title`, `start_char` et `end_char` (bornes dans `corpus_versions.content`).
- La section placée avant le premier chapitre (page de titre, table des matières) est exclue du mode marque-page, pour ne pas dévoiler l'intrigue.
- Gelés avec leur version de corpus.

#### `chunks` (1 635 lignes)
Passages de texte sur trois niveaux hiérarchiques : **macro** (un épisode de quelques pages) ▸ **méso** ▸ **micro**. C'est l'unité de base du RAG.
- Colonnes clés :
  - `level`, `parent_id` et `parent_level` : la hiérarchie ;
  - `chapter_id`, `position` ;
  - `content` ;
  - `start_char`, `end_char` : bornes dans le texte, avec la règle `end_char - start_char = longueur de content` ;
  - `page_start`, `page_end`, `token_count`.
- Recherche :
  - `embedding vector(1536)`, **uniquement sur les micro-chunks**, indexé en HNSW cosinus ;
  - `embedded_at` ;
  - `search_vector tsvector` : plein texte en français sans accents, calculé par PostgreSQL et indexé en GIN.
- La hiérarchie est contrôlée par une contrainte `CHECK` : un macro n'a pas de parent, le parent d'un méso est un macro, le parent d'un micro est un méso.

#### `corpus_summaries` (256 lignes)
Résumés générés par LLM à partir d'une version de corpus scellée.
- Niveaux (`level`) :
  - `chapter` : un par chapitre (`chapter_id`) ;
  - `macro` : un par chunk macro (`chunk_id`) ;
  - `book` : le synopsis.
- Colonnes : `content` (texte injecté dans le contexte du chatbot), `structured` (jsonb : lieux, déplacements, etc.), `embedding`, `model`, `prompt_version`, `prompt_sha256`, `llm_call_id`.
- Produits par un run `summarization`.
- **Insertion seule** : un nouveau prompt crée de nouvelles lignes. L'unicité porte sur (version, prompt, niveau, cible).

### D. Graphe de connaissances (KG)

#### `graph_versions` (4 lignes)
Un **graphe de connaissances** construit par un run `graph_build` sur une version de corpus scellée.
- `status` : `building` → `consolidating` → `finalized` (ou `failed` / `discarded`).
- `activation_state` : `candidate` → `active` → `archived`. Seul un graphe `finalized` peut être activé.
- **Un seul graphe actif par livre**, garanti par un index unique partiel.
- Colonnes : `extraction_model`, `consolidation_model`, `prompt_version`, `prompt_sha256`, `activated_at`, `deactivated_at`, `finalized_at`.
- Une fois finalisé, son contenu est gelé ; seule l'activation peut encore changer.

#### `predicates` (10 lignes)
**Vocabulaire fermé** des types de relations, commun à tous les livres.
- Colonnes :
  - `code` (snake_case, unique), `label`, `description` ;
  - `category` : `spatial`, `social`, `action`, `possession` ou `other` ;
  - `is_symmetric`, `active`.
- Exemples : `se_rend_a`, `est_localise_a`, `accompagne`, `rencontre` (symétrique), `voyage_avec` (symétrique), `emploie`, `aide`, `poursuit`, `parie_avec` (symétrique), `participe_a`.

#### `chunk_extractions` (1 023 lignes)
Une extraction LLM du graphe pour **un micro-chunk dans une version de graphe**. C'est l'unité de travail du pipeline KG et la **provenance** de chaque mention et de chaque preuve.
- `status` : `pending`, `processing`, `succeeded`, `skipped` ou `failed`.
- Colonnes : `attempts`, `result` (jsonb brut renvoyé par le LLM), `llm_call_id`, `processed_at`.
- Unique par (graphe, chunk). Seuls les micro-chunks sont concernés.

#### `entities` (1 033 lignes)
Personnages, lieux, organisations et objets d'une version de graphe.
- Colonnes :
  - `name` ;
  - `normalized_name` : minuscules, sans accents ni ponctuation ;
  - `entity_type` : `character`, `location`, `organization`, `object` ou `other` ;
  - `description`.
- Unique par (graphe, type, nom normalisé).

#### `entity_aliases` (2 078 lignes)
Les différentes formes sous lesquelles une entité est désignée (« Fogg », « Phileas Fogg », « le gentleman »…).
- Colonnes :
  - `normalized_alias`, `display_alias`, `mention_count` ;
  - `origin` : `name` (le nom principal) ou `extracted` ;
  - `is_ambiguous` : le même alias désigne plusieurs entités. Dans ce cas, `Roman::AliasResolver` choisit l'entité la plus mentionnée.

#### `entity_mentions` (8 983 lignes)
Chaque apparition d'une entité dans un micro-chunk, avec sa position exacte.
- Colonnes : `surface_text` (le texte tel qu'il apparaît), `start_char`, `end_char`, `chunk_id`, `chunk_extraction_id` (provenance).

#### `relations` (1 058 lignes)
**Faits consolidés** du graphe, sous la forme sujet → prédicat → objet (par exemple Fogg → `parie_avec` → Ralph).
- Colonnes :
  - `subject_entity_id`, `predicate_id`, `object_entity_id` : le sujet et l'objet doivent être différents ;
  - `assertion_type` : `explicit`, `inferred` ou `interpreted` ;
  - quatre scores sur 100 : `score_evidence_nature`, `score_evidence_quality`, `score_corroboration`, `score_extraction`.
- `confidence_score` est **calculé par PostgreSQL** : 0,40 E + 0,25 P + 0,20 C + 0,15 X. C'est un indicateur heuristique, pas une probabilité. `scoring_version` indique la formule utilisée.
- Unique par (graphe, sujet, prédicat, objet).

#### `relation_evidences` (1 654 lignes)
**Citation exacte** qui prouve une relation : chaque fait du graphe est rattaché à au moins un passage du texte.
- Colonnes : `quote`, `start_char`, `end_char`, `chunk_id`, `chunk_extraction_id`, `assertion_type`, `quality_score`, `extraction_confidence` (tous deux sur 100).

### D2. Narrative Backbone

Couche construite **après** le graphe, sans relancer l'ingestion (docs/NARRATIVE_BACKBONE_PHASE0.md). WI-1a livre la
table de version et les fiches personnages ; les événements, liens causaux, arcs et états suivront (WI-1b à WI-4).

#### `narrative_backbones`
Une **version du Narrative Backbone** d'un livre, construite par un run `narrative_build` à partir d'un graphe finalisé.
- Même cycle de vie que `graph_versions` : `status` `building` → `consolidating` → `finalized` (ou `failed` / `discarded`),
  `activation_state` `candidate` → `active` → `archived`. **Un seul backbone actif par livre** (index unique partiel).
- Colonnes : `version` (par livre), `model`, `prompt_version`, `prompt_sha256` (prompt, réglages et résumés servis),
  `stats` (bilan des étapes), `finalized_at`, `activated_at`, `deactivated_at`.
- Clés étrangères composites : le graphe appartient au même livre et au même corpus ; le run est un `narrative_build`
  de ce corpus.
- Garde PostgreSQL : naît uniquement sur un graphe finalisé ; une fois finalisé, seule l'activation change ;
  suppression interdite hors purge d'un livre.

#### `character_profiles`
La **fiche d'un personnage** (2 à 4 phrases) affichée dans la fiche de l'Explorer, rédigée à partir des seules données
du pipeline (rôle du synopsis, relations du graphe avec leur citation, phrases des résumés).
- Colonnes : `entity_id` (personnage du graphe du backbone), `role_label`, `summary` (40 à 700 caractères),
  `spoiler_chapter` (chapitre le plus avancé sur lequel la fiche s'appuie : masquée si le marque-page est avant),
  `sources` (relations et chapitres utilisés, nombre d'essais), `model`, `prompt_sha256`, `llm_call_id`.
- Unique par (backbone, entité). Gelée avec son backbone (garde `roman_guard_narrative_child`).

### E. Pipeline et traçabilité IA

#### `pipeline_runs` (16 lignes)
Une **exécution du pipeline** sur une version de corpus.
- `kind` : `ingestion`, `graph_build`, `summarization` ou `narrative_build`.
- `status` : `running`, `paused`, `succeeded`, `failed` ou `cancelled`.
- Colonnes :
  - `ai_config` : instantané complet de `config/roman_ai.yml` au lancement ;
  - `generation_model`, `embedding_model`, `prompt_version`, `prompt_sha256`, `chunks_expected` ;
  - `pause_reason` : `budget`, `manual` ou `error` ;
  - `started_at`, `finished_at`.
- Règles :
  - **un seul run ouvert** (`running` ou `paused`) par version et par type ;
  - un run terminé est figé ;
  - un run `graph_build` ou `narrative_build` doit avoir un modèle et un prompt.

#### `llm_calls` (1 464 lignes)
Chaque **appel API du pipeline**, avec sa requête et sa réponse brutes, pour l'audit et la reproductibilité.
- `purpose` : `embedding`, `kg_extraction`, `kg_consolidation`, `summary`, `character_profile`, `narrative_extraction` ou `narrative_verification` (ces deux dernières réservées aux phases WI-1b et suivantes).
- `status` : `in_flight` → `succeeded` ou `failed`, puis figé.
- Colonnes :
  - `request` (jsonb), `request_sha256`, `response`, `response_sha256` ;
  - `finish_reason`, `http_status` ;
  - tokens (entrée, sortie, cache), `duration_ms`, `cost_usd`.
- Un appel réussi conserve obligatoirement sa réponse brute, sauf pour les embeddings.

### F. Budget IA

#### `ai_budgets` (1 ligne)
Budget IA d'une campagne : le plafond de dépense.
- Colonnes :
  - `code` (unique, par exemple `etape4-validation`) ;
  - `cap_usd` (plafond), `reserved_usd`, `spent_usd` ;
  - `safety_margin` : entre 0 et 1 ;
  - `status` : `open`, `exhausted` ou `closed`.
- Le plafond est protégé contre les appels simultanés par un `UPDATE` conditionnel atomique.

#### `ai_spend_entries` (739 lignes)
**Journal comptable** des dépenses IA. Chaque appel suit ce cycle :
1. il est d'abord **réservé** (coût estimé) ;
2. puis il est **réglé** au coût réel (`settled`), ou **libéré** (`released`), ou compté comme dépensé si l'issue est inconnue (`unknown`, approche pessimiste).
- `scope` : `pipeline` ou `conversation`.
- `purpose` : `embedding`, `kg_extraction`, `kg_consolidation`, `summary`, `character_profile`, `narrative_extraction`, `narrative_verification`, `evaluation_judge`, `rerank`, `chat_answer`, `query_embedding` ou `cache_check`.
- Colonnes :
  - le tarif appliqué est **enregistré dans la ligne** (`price_*_per_mtok`, `pricing_version`, `pricing_source`), jamais relu depuis la configuration courante ;
  - tokens estimés et tokens réels ;
  - `idempotency_key` (unique), `provider_request_id` ;
  - liens optionnels vers `pipeline_run`, `llm_call`, `chat`, `message`.
- Une entrée réglée n'est **jamais modifiée**. Une erreur se corrige par une écriture compensatoire : `entry_kind = 'adjustment'` avec `adjusts_entry_id`.

### G. Conversation et lecture

#### `chats` (16 lignes)
Une conversation d'un lecteur à propos d'un livre.
- `mode` : `discussion` ou `alternative` (« Et si… »).
- `theme` : `histoire`, `univers`, `auteur`, `personnage` ou `alternative`.
- `alteration_type`, en mode alternative : `tete`, `evenement` ou `personnalite`.
- `suggestions_enabled`, `setup` (jsonb : réglages de la conversation).

#### `messages` (32 lignes)
Les messages d'un chat.
- Colonnes : `role` (utilisateur ou assistant), `content`, `suggestions` (jsonb : relances proposées au lecteur).

#### `message_sources` (137 lignes)
Les **sources utilisées pour construire une réponse** du chatbot. Elles sont affichées sous la réponse.
- `source_type` : `chunk` (passage), `relation` (fait du graphe) ou `summary` (résumé). Une seule cible est renseignée, selon le type.
- Le classement du retrieval hybride est conservé :
  - `rank` (unique par message) ;
  - `distance` (vectorielle), `rrf_score` (fusion de rangs), `rerank_score`, `final_score` ;
  - `channels` : les canaux qui ont trouvé la source (vecteur, plein texte, graphe…).
- Enregistre aussi la version de corpus et la version de graphe utilisées pour la réponse.

#### `answer_records` (6 lignes)
**Réponses conservées en entier**. Elles servent à la fois de trace complète et de **cache partagé** entre lecteurs.
- Clé de réutilisation :
  - `question_normalized`, `question_sha256` ;
  - `question_embedding` (HNSW), pour retrouver une question similaire ;
  - `book_id`, `graph_version_id`, `corpus_version_id` ;
  - `answer_prompt_sha256` ;
  - `reading_limit_chapter` : la portée de lecture (anti-spoiler).
- Contenu :
  - `answer`, `payload`, `sources` ;
  - `intent`, `scope`, `keywords`, `profile`, `model` ;
  - tokens, `cost_usd`, `duration_ms`.
- Partage et qualité : `shareable`, `reuse_count`, `feedback_up`, `feedback_down`, `revoked_at` (retrait du partage si la réponse est trop mal notée).
- Le contenu est figé. La question d'origine n'est jamais montrée à un autre lecteur.

#### `answer_record_uses` (6 lignes)
Rattache un message assistant à la réponse conservée qui l'a produit.
- `kind` :
  - `computed` : la réponse a été calculée pour ce message ;
  - `reused` : elle venait du cache, avec un `match_level` `exact` ou `similar` et une `similarity`.
- Colonnes : `verified_by_llm`, `feedback` (−1 ou 1 : l'avis 👍 / 👎 du lecteur).

#### `exploration_events` (61 lignes)
Journal des **gestes d'exploration** d'un lecteur dans le graphe.
- `kind` : `entity_opened`, `entity_expanded`, `relation_opened`, `passage_opened`, `chapters_viewed` ou `question_asked` (écrit par le serveur).
- Colonnes : `entity_id`, `relation_id`, `chunk_id`, `chapter_from`, `chapter_to`, `stable_key`, `payload`.
- **Insertion seule**. Strictement personnel : toujours lu à travers l'utilisateur connecté.

#### `artefacts` (0 ligne)
Production rattachée à un chat. La table est vide et ne contient pour l'instant que `chat_id` : c'est une fonctionnalité prévue mais pas encore développée.

---

## 4. Requêtes utiles

```sql
-- Livres, versions de corpus et graphe actif
SELECT b.id, b.title, cv.id AS corpus_version, cv.status,
       gv.id AS graph_version, gv.activation_state
FROM books b
LEFT JOIN corpus_versions cv ON cv.book_id = b.id
LEFT JOIN graph_versions gv ON gv.corpus_version_id = cv.id
ORDER BY b.id, cv.version;

-- Volume du graphe par version
SELECT gv.id, gv.book_id, gv.status, gv.activation_state,
       (SELECT count(*) FROM entities e WHERE e.graph_version_id = gv.id) AS entities,
       (SELECT count(*) FROM relations r WHERE r.graph_version_id = gv.id) AS relations
FROM graph_versions gv ORDER BY gv.id;

-- Dépense IA par usage
SELECT purpose, sum(coalesce(actual_usd, reserved_usd)) AS usd
FROM ai_spend_entries GROUP BY 1 ORDER BY 2 DESC;
```
