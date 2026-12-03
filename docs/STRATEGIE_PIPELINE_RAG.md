# Roman 2.0 : stratégie du pipeline (de l'import PDF à la réponse du chatbot)

Note pour l'équipe. Fournisseur IA unique : **OpenAI** (`gpt-4o-mini`, `text-embedding-3-small`).
Tous les noms de modèles, profils et tarifs sont dans `config/roman_ai.yml`.

## 1. Ingestion : un PDF devient une version de corpus
`Roman::Ingestion::Importer`
- Le texte est extrait, nettoyé et découpé en chapitres, avec le pipeline du labo réutilisé à l'identique (`lib/roman_pipeline`).
- Le même PDF (même empreinte SHA-256) n'est jamais importé deux fois.
- Après les embeddings, la version de corpus est **scellée** : ses chapitres et chunks ne changent plus (triggers PostgreSQL).

## 2. Découpage multi-niveaux (`chunks.parent_id`)

| Niveau | Taille moyenne | Roman pilote | Rôle |
|---|---|---:|---|
| **micro** | ≈ 950 caractères | 447 | Seul niveau vectorisé : sert à **trouver** (vecteur, plein texte, graphe). |
| **méso** | ≈ 2 200 caractères | 193 | Unité de **lecture** : les micro trouvés sont regroupés sous leur méso, sans doublon. |
| **macro** | ≈ 5 500 caractères | 77 | **Épisode** : contexte large (causes, conséquences) et résumé d'épisode. |

## 3. Enrichissements produits une fois par roman (≈ 0,25 $ pour le pilote)

| Enrichissement | Contenu | Sert à |
|---|---|---|
| Embeddings micro | vecteurs 1536 dimensions | recherche sémantique |
| Graphe de connaissances | 1 extraction par micro-chunk, consolidation déterministe : entités, alias, relations avec citation exacte et score de confiance | faits `[F]`, chronologie d'une relation `[T]`, itinéraire `[I]`, co-présence des personnages |
| Résumés de **chapitres** (38) | résumé + événements, lieux réels, transports, repères de temps | ordre du récit, questions d'ensemble `[C]` |
| Résumés d'**épisodes** (77, chunks macro) | résumé court + mêmes repères | détail d'un épisode `[M]` |
| **Synopsis** du livre | vue d'ensemble, personnages et évolution, thèmes, dénouement | interprétation `[R]` (son itinéraire généré n'est pas utilisé : peu fiable) |

Toutes ces étapes sont **idempotentes et tracées** : `llm_calls`, budget réservé puis réglé, cache des réponses déjà payées.
`bin/rails roman:process BOOK_ID=… PDF=…` enchaîne tout, sans intervention.

## 4. À chaque question : un contexte adapté au type de question

1. **Analyse** (sans IA) : intention (identification, cause, chronologie, interprétation…) et portée (épisode ou tout le récit).
2. **Recherche :** 5 canaux sur les micro-chunks (2 vectoriels, 2 plein texte, 1 graphe), fusion RRF, regroupement en unités méso, reclassement des 16 meilleures (1 appel).
3. **Contexte selon le profil**, toujours présenté dans l'ordre du récit :

| Type de question | Exemple | Contexte envoyé |
|---|---|---|
| Factuelle (`local`) | « Comment Fogg apprend-il qu'il a gagné ? » | 6 passages méso + 3 résumés d'épisodes + 3 résumés de chapitres |
| Causale (`causal`) | « Pourquoi un éléphant ? » | meilleur passage élargi au **macro** + 4 méso + épisodes + chapitres |
| Interprétative (`interpretive`) | « Fogg est-il froid ? » | synopsis + 8 chapitres + 6 épisodes + 6 passages + faits du graphe |
| Globale (`global`) | « Raconte le voyage dans l'ordre » | synopsis + **tous** les chapitres + 6 épisodes + 4 passages + itinéraire et chronologie du graphe |

4. **Réponse :** `gpt-4o-mini`. Le modèle cite ses sources (`[S]`, `[M]`, `[C]`, `[R]`, `[F]`, `[T]`, `[I]`) et distingue le fait de l'interprétation. Toutes les sources sont enregistrées (`message_sources`) et affichées sous la réponse.

## 5. Résultats et coûts
- **Campagne de 15 questions :** v1 (passages seuls) 6 bonnes → v2 (résumés de chapitres, profils, graphe) 12 bonnes, 0 fausse → v3 (+ épisodes) 11 bonnes, 0 fausse. Écart non significatif sur une seule exécution.
- **Coût d'une question :** ≈ 0,002 à 0,004 $, pour 5 à 15 s.
- **Commandes :**
  - `bin/rails roman:eval BOOK_ID=1` : rejoue la campagne ;
  - `bin/rails test` : 99 tests, sans aucun appel API.
