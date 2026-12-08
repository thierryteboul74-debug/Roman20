# Narrative Backbone & What If : Phase 0, audit et proposition d'architecture

*Branche `feature/narrative-backbone-whatif` · 8 décembre 2026 · **proposition à valider***

Ce document répond à la « première mission » de [WHAT IF SPEC.md](WHAT%20IF%20SPEC.md) (§ 20) et au besoin
complémentaire de **fiche descriptive des personnages** dans la carte d'information de l'Explorer.

> **Rien n'a été modifié.** Aucune migration, aucun modèle existant touché, aucun appel LLM, aucun enrichissement
> lancé. Tous les chiffres et extraits ci-dessous ont été lus en base (`roman20_development`) le 08/12/2026.

---

## 0. Synthèse

1. **Les données existantes suffisent, mais pas sous la forme que suppose la spec.**
   - Il n'existe **pas de résumés méso** : seulement des résumés de chapitre, d'épisode (chunk macro) et le synopsis.
   - Le KG ne contient **aucun événement** : ses entités sont des personnages, lieux, organisations et objets, et ses
     10 prédicats sont spatiaux ou sociaux.
   - Les événements n'existent que dans le JSON des résumés (`structured.events`), sans identifiant, sans référence
     aux chunks et avec des erreurs.
   - Le Backbone est donc une **donnée nouvelle**, pas une duplication du KG.
2. **Les résumés ne sont pas des preuves.** Sur la seule séquence pilote étudiée, deux résumés de chapitre
   contredisent le texte (voir § 1.3). La passe « micro » de vérification sur le texte n'est pas optionnelle.
3. **Les fiches personnages sont la première étape du pipeline narratif.** Elles ne demandent que le KG et les
   résumés, coûtent environ 0,02 $ pour le pilote et donnent tout de suite de la valeur à l'Explorer. Elles posent
   aussi l'infrastructure du Backbone (version, run, budget, cache) sur un cas simple, avant l'extraction causale.
4. **L'architecture reprend à l'identique les mécanismes qui ont fait leurs preuves pour le KG** :
   - versions immuables ;
   - passerelle IA unique (`Roman::Ai::Gateway` : cache, budget, traçabilité) ;
   - runs de pipeline idempotents ;
   - consolidation déterministe en Ruby ;
   - preuves par citation exacte.
5. **Le moteur contrefactuel est déterministe.** La propagation des conséquences est un parcours de graphe en Ruby,
   testable sans LLM. Le LLM n'intervient que pour interpréter une hypothèse libre, proposer trois directions et
   rédiger.
6. **Le schéma proposé compte 14 nouvelles tables**, créées par phase (2 seulement pour la première), et modifie
   les contraintes `CHECK` de 3 tables existantes. Pas de Neo4j : quelques centaines de liens par livre se
   parcourent en Ruby ou en CTE récursive.
7. **Coût estimé.** Environ **0,25 à 0,35 $** pour le Backbone complet du pilote et environ **5 à 8 $** pour les
   14 livres. Un scénario What If coûte environ **0,01 $** jusqu'au premier récit.
8. **Décisions demandées** : voir § 9 (une dizaine de points, dont un conflit de style entre la spec et
   CLAUDE.md).

---

## 1. État des lieux des données disponibles

### 1.1 Volumes (graphes actifs)

| Livre | Chap. | Macro | Méso | Micro | Résumés (chap. / macro / livre) | Personnages KG | Relations KG |
|---|---:|---:|---:|---:|---|---:|---:|
| **Le Tour du monde en 80 jours** (pilote, cv 1, gv 1) | 38 | 77 | 193 | 447 | 38 / 77 / 1 | 83 (30 avec ≥ 5 mentions) | 507 |
| Alice au pays des merveilles | 13 | 31 | 78 | 183 | 13 / 31 / 1 | 65 | 156 |
| De l'autre côté du miroir | 13 | 33 | 84 | 202 | 13 / 33 / 1 | 48 | 193 |
| Le petit prince | 28 | 31 | 50 | 99 | 28 / 31 / 1 | 20 | 89 |
| Fondation | 50 | 87 | 198 | 451 | 50 / 87 / 1 | 99 | 437 |
| Le Da Vinci code | 20 | 52 | 123 | 281 | 20 / 52 / 1 | 140 | 66 |
| Les arcanes du chaos, Prime Time, Shift, Wool | 92–102 | 149–213 | 328–453 | 754–973 | complets | 119–172 | 618–886 |
| Fellowship, Two Towers, Return of the King | 24–64 | 147–172 | 396–476 | 867–1 094 | complets | 142–710 | 919–1 573 |
| Sapiens (non-fiction) | 30 | 149 | 400 | 942 | complets | 376 | 538 |

Au total : 14 livres, 698 résumés de chapitre, 1 640 résumés d'épisode et 766 personnages cités au moins 5 fois.

### 1.2 Ce que la spec suppose et ce qui existe

| La spec suppose | Réalité en base | Conséquence |
|---|---|---|
| Résumés **macro, méso, micro** | `corpus_summaries.level` ∈ `chapter`, `macro` (un par chunk macro = épisode), `book` (CHECK). **Aucun résumé méso.** | Les trois passes sont réaffectées aux niveaux existants (§ 3). Aucun nouveau résumé n'est nécessaire. |
| KG avec **événements** et **temporalité** | `entities.entity_type` ∈ character, location, organization, object, other. Prédicats : `se_rend_a`, `est_localise_a`, `accompagne`, `rencontre`, `voyage_avec`, `emploie`, `aide`, `poursuit`, `parie_avec`, `participe_a`. La temporalité se réduit à la position des preuves (chapitre, chunk). | Les événements et les causalités sont une couche **nouvelle** qui **référence** les entités du KG (acteurs, lieux) sans les dupliquer. |
| Événements identifiables | `structured.events` des résumés de chapitre (3 à 10) et d'épisode (2 à 6) : description, lieu, personnages, transport. **Ni identifiant, ni référence aux chunks**, et des doublons entre les deux niveaux. | Ce sont des **candidats**, à consolider puis prouver sur le texte. |
| Temps de l'histoire | `structured.time_markers` : texte libre (« 22 octobre », « midi et demi »). | Suffisant pour un `story_time_label` et un ordre chronologique, pas pour un calendrier calculé. |
| Description des personnages | `entities.description` = **une phrase d'un seul passage**, souvent hors sujet (Fix : « Ce Fix devait surveiller avec le plus grand soin tous les voyageurs prenant la route de Suez »). Le synopsis contient rôle et évolution des **4** personnages principaux seulement. `Roman::EntityPortrait` (sans IA) existe mais **n'est plus affiché** depuis la refonte de l'Explorer. | Une fiche de 3 à 4 lignes doit être **générée** (§ 4.4). `EntityPortrait` reste le repli gratuit. |
| Module What If | `chats.mode = 'alternative'` : un conteur LLM libre (`ChatResponseJob#tell_alternative`), sans structure, sans conséquences calculées. La table `artefacts` est vide et ne contient que `chat_id`. | Le What If est à construire. Les histoires alternatives existantes restent consultables. |
| Infrastructure IA | `Roman::Ai::Gateway` : trace (`llm_calls`), réservation puis règlement du budget (`ai_spend_entries`), **cache par empreinte de requête** (réponse rejouée à coût nul), idempotence. | À réutiliser telle quelle, après extension des listes `CHECK` (§ 6.3). |

### 1.3 Qualité observée : les résumés ne suffisent pas comme preuves

Les trois constats ci-dessous ont été relevés sur la seule séquence Bombay → Calcutta (chapitres X à XV).

| Source | Ce que dit le résumé | Ce que dit le texte | Conséquence pour le Backbone |
|---|---|---|---|
| Résumé ch. X (id 11), `events` | « Fix décide de suivre Fogg dans le train pour Calcutta. » Le `summary` du même résumé dit l'inverse. | micro #370 : « Fix allait monter dans un wagon séparé, quand une pensée le retint et modifia subitement son projet de départ. » | Contradiction **interne** au résumé. Un graphe construit sur les `events` seuls ferait voyager Fix avec Fogg. |
| Résumé ch. XIII (id 14) | « le rajah, d'apparence morte, se redresse soudainement. C'est alors que Passepartout en profite pour sauver Aouda » | micro #417 : « C'était Passepartout lui-même qui s'était glissé vers le bûcher […] avait arraché la jeune femme à la mort ! » | Mauvaise attribution de l'acte décisif d'un arc. |
| KG, relations de Mrs. Aouda | `Phileas Fogg —parie_avec→ Mrs. Aouda` (explicit, 87/100) | Aucun pari entre eux. | Le KG est fiable pour **qui est où et avec qui**, pas pour **pourquoi**. |

> **Leçon : toute relation causale doit être vérifiée sur les micro-chunks avant d'être enregistrée.** C'est
> exactement le risque de « faux positif causal » signalé par la spec (§ 13).

---

## 2. Cartographie des modèles, tables et relations

### 2.1 Couches existantes et nouvelles couches

```mermaid
flowchart TB
  subgraph Source["1. Source (existant, gelé)"]
    CV[corpus_versions] --> CH[chapters]
    CV --> CK["chunks macro ▸ méso ▸ micro"]
    CV --> CS["corpus_summaries chapter / macro / book"]
  end
  subgraph Knowledge["2. Knowledge (existant, gelé)"]
    GV[graph_versions] --> EN[entities + entity_aliases]
    GV --> RE[relations + relation_evidences]
  end
  subgraph Backbone["3. Narrative Backbone (nouveau, versionné, gelé une fois finalisé)"]
    NB[narrative_backbones] --> CP[character_profiles]
    NB --> NE[narrative_events] --> NP[narrative_participants]
    NB --> NL[narrative_links]
    NB --> NA[narrative_arcs] --> NAE[narrative_arc_events]
    NB --> CST[character_states]
    NB --> EV[narrative_evidences]
  end
  subgraph WhatIf["4-5. Counterfactual & Creative (nouveau, propre à chaque lecteur)"]
    WS[what_if_scenarios] --> WB["what_if_branches (arbre)"]
    WB --> WI[what_if_interventions]
    WB --> WE["what_if_events (surcouche)"]
    WS --> WA[what_if_artifacts]
  end
  CV --> GV
  GV --> NB
  EN -. référencées .-> NP
  EN -. référencées .-> CP
  EN -. référencées .-> CST
  CK -. preuves .-> EV
  CS -. candidats .-> NE
  NB --> WS
  NE -. cible .-> WI
  NE -. canon hérité .-> WE
```

### 2.2 Conventions existantes que le Backbone doit respecter

| Convention | Où | Application au Backbone |
|---|---|---|
| Version **immuable** après finalisation : triggers `roman_guard_*`, concern `LockedWithParentVersion`, interdiction de `TRUNCATE` | `corpus_versions`, `graph_versions` et tables filles | `narrative_backbones` suit le même cycle : `building` → `consolidating` → `finalized`, avec `activation_state` `candidate` / `active` / `archived` et un seul actif par livre. |
| Clés étrangères **composites** qui empêchent de mélanger deux versions | `chunks (corpus_version_id, chapter_id)`… | `narrative_*` portent `narrative_backbone_id`, et les références aux entités passent par `(graph_version_id, entity_id)`. |
| Énumérations en `CHECK`, pas en enum PostgreSQL | partout | Idem pour `event_type`, `link_type`, `status`… |
| Passerelle IA unique avec cache par `request_sha256` | `Roman::Ai::Gateway#complete_json_for_pipeline` | Toutes les passes l'utilisent. Une nouvelle version du Backbone rejoue gratuitement les réponses déjà payées si le prompt n'a pas changé. |
| Run de pipeline : un seul ouvert par version et par type, `ai_config` figé | `pipeline_runs` | Nouveau `kind = 'narrative_build'`. |
| Consolidation **déterministe** (aucun appel API) | `KnowledgeGraph::Consolidator` (deterministic-v4) | La déduplication des événements et la résolution des identités (`Roman::AliasResolver`) se font en Ruby. |
| Citation exacte, localisée dans un micro-chunk | `relation_evidences (quote, start_char, end_char, chunk_id)` | `narrative_evidences` reprend le même format, avec le même contrôle de localisation que `ExtractionValidator`. |
| Export, import et purge d'un livre | `Roman::Transfer`, `Roman::BookPurge`, `BookDeletion` | Les nouvelles tables doivent y être ajoutées. C'est un oubli facile, donc listé dans chaque phase. |
| Anti-spoiler (marque-page) | `Perspective.reading_limit_for`, `EntityPortrait(reading_limit:)` | Fiches personnages : repli sur `EntityPortrait` quand la fiche dépasse le marque-page (§ 4.4). |

---

## 3. Comment les niveaux de corpus alimentent le Backbone

### 3.1 Réaffectation des trois passes de la spec

| Passe (spec § 5.1) | Données réellement utilisées | Granularité d'appel (pilote) | Produit |
|---|---|---|---|
| **Macro** : structure globale | Synopsis (`book`) + 38 résumés de chapitre (`content` + `structured`) | 1 appel (un par partie pour les longs livres) | 30 à 50 **événements structurants**, phases du récit, **arcs candidats** |
| **Méso** : séquences | Pour chaque chapitre : son résumé + ses résumés d'épisode (macro) + le registre des événements structurants (contexte) | 38 appels | Événements intermédiaires rattachés à un **épisode** (chunk macro), décisions, motivations, **liens candidats** locaux |
| **Micro** : preuves | Texte des micro-chunks : ceux de l'épisode pour un événement, ceux de la cause **et** de l'effet pour un lien | ≈ 77 appels par épisode + ≈ 50 pour les liens à longue portée | Pour chaque élément : verdict (`soutenu`, `non trouvé`, `contredit`), **citation exacte** localisée et niveau (`explicit` ou `inferred`) |
| **Consolidation** | Résultats des 3 passes + KG | Ruby, aucun appel | Registre canonique : doublons fusionnés, acteurs résolus en `entity_id`, ordres calculés, éléments non prouvés écartés ou marqués |

Le mot « méso » de la spec désigne donc ici le **résumé d'épisode** (chunk macro d'environ 5 500 caractères),
seul niveau intermédiaire résumé. Créer des résumés méso (193 de plus pour le pilote) n'apporterait rien que les
micro-chunks ne donnent déjà en passe 3.

### 3.2 Règles de chaque passe

- **Passe macro** : identifier, pas justifier. Le LLM reçoit la liste des personnages du KG (nom canonique et
  alias) et doit les réutiliser. Chaque événement porte le ou les chapitres où il se déroule.
- **Passe méso** :
  - le LLM reçoit les événements structurants déjà connus et doit les **réutiliser** (par clé) plutôt que les
    recréer ;
  - c'est ainsi qu'on évite de « reconstruire toute l'histoire à partir de centaines de chunks indépendants »
    (spec § 5.1) ;
  - chaque lien candidat porte un type, une force et une justification, et doit relier deux événements du
    registre.
- **Passe micro** :
  - le LLM ne reçoit que des passages numérotés et la liste des éléments à vérifier ;
  - il renvoie des **citations** ;
  - Ruby localise chaque citation dans son micro-chunk, comme pour le KG ;
  - une citation introuvable invalide la preuve ;
  - une causalité **dite par le texte** devient `explicit` (exemple : micro #713, § 5.2) ;
  - une causalité **déduite** reste `inferred`, avec sa justification ;
  - un lien sans preuve n'est jamais enregistré comme canonique.
- **Règle anti-faux-positif** : `PRECEDES` (succession) est calculé en Ruby à partir de l'ordre chronologique. Il
  n'est **jamais** demandé au LLM et **jamais** traité comme une cause par le moteur.

---

## 4. Modèle conceptuel des quatre graphes

Les quatre représentations partagent les **mêmes identifiants**.
- Événements : `narrative_events.id`, avec une `stable_key` lisible (`ch12-fogg-decide-sauver-femme`).
- Entités : `entities.id` du graphe actif.
- Toutes sont rattachées à une **même** `narrative_backbones.id`.

### 4.1 Event Graph

- **Champs** : `stable_key`, `title`, `description`, `event_type` (décision, rencontre, révélation, conflit,
  déplacement, obstacle, action, état), `importance` (1 à 5), `confidence`, `validation_status` (`proposed`,
  `verified`, `rejected`, `human_validated`).
- **Participants** (`narrative_participants`) : entité du KG et rôle (`agent`, `patient`, `witness`, `location`,
  `object`).
- **Temps du récit** : `narrative_order`, calculé en Ruby à partir de `(chapitre, position du chunk)` des preuves.
- **Temps de l'histoire** : `story_order` (rang chronologique) et `story_time_label` (« 22 octobre, 9 h »).
  - Pour un récit linéaire, `story_order` = `narrative_order`.
  - La passe macro signale les analepses (exemple : § 5.1, E21).
- **Ancrage** : `chapter_id` et `chunk_id` (épisode macro).

### 4.2 Causal Dependency Graph

Un **lien** (`narrative_links`) relie un événement source à un événement cible. Il porte :

| Attribut | Valeurs |
|---|---|
| `link_type` | CAUSES, ENABLES, REQUIRES, PREVENTS, MOTIVATES, TRIGGERS, ALTERNATIVE_TO (PRECEDES : calculé, voir § 3.2) |
| `strength` | `necessary`, `contributive`, `facilitating`, `alternative` |
| `assertion` | `explicit` (le texte le dit), `inferred` (déduit et justifié). Voir **CANON / INFERENCE** au § 4.6 |
| `condition_group` | entier, pour les conditions AND/OR (voir ci-dessous) |
| `justification`, `confidence`, `validation_status` | texte, 0 à 100, comme pour les événements |

**AND / OR sans table supplémentaire.** Les conditions nécessaires d'un événement sont écrites sous **forme
normale disjonctive** :
- les liens `necessary` qui arrivent sur un événement avec le **même** `condition_group` forment un **ET** ;
- des groupes **différents** sont des chemins **alternatifs** (**OU**) ;
- l'événement reste possible tant qu'**un** groupe est entièrement satisfait.

C'est ce qui empêche de supprimer en cascade tous les descendants (spec § 4.2). Un événement sans lien entrant est
indépendant : il est conservé par défaut.

> **Simplification proposée (à valider).** Une condition portant sur un **état** (« Fogg a deux jours d'avance »)
> est représentée par l'**événement qui a produit cet état** (« Le Mongolia arrive deux jours en avance »). On évite
> ainsi un modèle de conditions sur états séparé. La table `NarrativeCondition` de la spec devient la colonne
> `condition_group`.

### 4.3 Narrative Arc Graph

- **Arc** (`narrative_arcs`) : `title`, `arc_type` (personnage, relationnel, conflit, quête, mystère, secondaire,
  collectif), `status` (`open`, `resolved`, `interrupted`), `initial_state`, `objective`, `conflicts` (jsonb),
  `evolution`, `resolution` (vide si l'arc n'est pas résolu).
- **Protagonistes** : `narrative_participants` avec `narrative_arc_id`. La même table sert aux événements et aux
  arcs, avec une contrainte « l'un ou l'autre ».
- **Événements d'un arc** (`narrative_arc_events`) : rôle (`setup`, `step`, `turning_point`, `climax`,
  `resolution`) et position. Un événement peut appartenir à plusieurs arcs.

### 4.4 Character & World State Model, et fiches personnages

**Fiche personnage** (`character_profiles`, la demande de l'Explorer).
- **Contenu** : `summary` de 3 à 4 lignes (≈ 300 à 450 caractères), `role_label` (« Domestique de Fogg »),
  `spoiler_chapter` (dernier chapitre dont la fiche utilise le contenu), `sources` (ids des résumés et relations
  utilisés), modèle, empreinte du prompt, `llm_call_id`.
- **Entrées, uniquement issues du pipeline** :
  - entité KG, alias et relations les plus sûres avec leurs citations ;
  - entrée du synopsis si le personnage en fait partie ;
  - phrases des résumés de chapitre et d'épisode qui le nomment, sélectionnées en Ruby comme le fait déjà
    `EntityPortrait#chapter_sentence`.
- **Garde-fous** :
  - consigne « n'utilise aucune connaissance extérieure » : ces romans sont célèbres et le modèle les connaît ;
  - contrôle Ruby après génération : tout nom propre de la fiche doit exister dans les alias du KG, sinon la fiche
    est rejetée.
- **Périmètre** : personnages cités au moins 5 fois (seuil configurable) : 30 pour le pilote, 766 pour les 14 livres.
- **Affichage** (Explorer, sous le nom dans la fiche entité) :
  - `character_profiles.summary` ;
  - sinon, ou si le marque-page est actif et `spoiler_chapter` le dépasse : `EntityPortrait` (sans IA, déjà
    anti-spoiler).

**État d'un personnage** (`character_states`), un instantané par **événement charnière**, pas à chaque événement.
- Champs : `entity_id`, `from_event_id` (début de validité de l'état), `facets` (jsonb : situation, objectifs,
  motivations, ressources, position sociale, état physique, relations).
- `knowledge` (jsonb) : liste de `{fait, appris_à: event_id}`. C'est ce qui permet le contrôle « un personnage ne
  peut agir sur un secret qu'il n'a pas encore découvert ».
- **État du monde** : mêmes instantanés avec `entity_id` nul (contexte, règles, situation des lieux importants).
  Réservé à la phase 6 s'il ne sert pas au MVP.

> La fiche personnage est la **synthèse stable** d'un personnage. Les états sont sa **trajectoire**. Le What If
> réutilise les deux : la fiche pour présenter un personnage, les états pour la « Character Fate Map »
> (canon ↔ alternative).

### 4.5 Branching Potential

Score **calculé en Ruby** et **expliqué**. Les facteurs sont stockés dans `branching_factors` (jsonb) et les
poids figurent dans `config/roman_ai.yml` (section `narrative`).

| Facteur | Mesure | Poids initial |
|---|---|---:|
| Centralité causale | descendants atteignables par des liens `necessary` ou `contributive` (normalisé) | 0,30 |
| Importance narrative | `importance` / 5 | 0,20 |
| Multiplicité des arcs | nombre d'arcs (plafonné à 3) / 3 | 0,15 |
| Alternatives plausibles | `event_type = décision` ou lien `ALTERNATIVE_TO` existant | 0,20 |
| Propagation | somme des importances des descendants (normalisée) | 0,15 |

Le score sert à **classer** les 5 à 10 points de divergence proposés. Il n'est **jamais affiché** comme un chiffre
(CLAUDE.md § 2.2). L'interface présente la raison (« Cette décision conditionne toute la fin du roman »).

### 4.6 Trois niveaux de vérité toujours distingués

| Niveau | Où il vit | Exemple |
|---|---|---|
| **CANON** | `narrative_events` et `narrative_links` avec `assertion = explicit`, prouvés par citation | Le mariage a conduit Passepartout chez le révérend (micro #713) |
| **INFERENCE** | `narrative_links` avec `assertion = inferred`, justification et confiance | L'itinéraire par la forêt a rendu possible la rencontre du cortège |
| **ALTERNATIVE** | uniquement dans `what_if_*`, jamais dans le Backbone | « Fogg arrive à Kholby un jour plus tard » |

Dans l'interface, les niveaux sont dits avec des mots (« Dans le livre », « Interprétation », « Votre version »),
sans score.

---

## 5. Exemple concret : de Bombay à Calcutta, et ce qui en dépend jusqu'au dénouement

*Reconstruit à la main par l'agent à partir des résumés et des micro-chunks du pilote (corpus 1, graphe 1), sans
appel LLM. C'est la **cible** que le pipeline doit atteindre, et le premier élément du **jeu de référence** du
benchmark (§ 8, WI-2).*

### 5.1 Registre des événements

| Id | Événement | Type | Ch. | Temps de l'histoire | Preuve |
|---|---|---|---|---|---|
| E1 | Le Mongolia arrive à Bombay avec deux jours d'avance | état | IX | 20 oct. | micro #360 |
| E2 | Passepartout entre chaussé dans la pagode de Malebar-Hill | action | X | 20 oct. | résumé ch. X ; micro #441 (jugement) |
| E3 | Fogg et Passepartout prennent le train Bombay → Calcutta | déplacement | X–XI | 20 oct., 20 h | micro #370 |
| E4 | Fix renonce à monter dans le train et reste à Bombay | décision | X | 20 oct., 20 h | micro #370, #367 |
| E5 | La voie est interrompue à Kholby : 50 milles sans rails | obstacle | XI | 22 oct. | micro #383 |
| E6 | Fogg achète l'éléphant Kiouni et part avec un guide parsi | décision | XI | 22 oct., 9 h | micro #387, #390 |
| E7 | Le groupe croise le cortège du sutty en forêt | rencontre | XII | 23 oct., 16 h | résumé ch. XII ; micro #404 |
| E8 | Fogg décide de sauver la femme (« J'ai encore douze heures d'avance ») | **décision** | XII | 23 oct. | micro #404 |
| E9 | Passepartout, substitué au rajah sur le bûcher, enlève Aouda | action | XIII | 24 oct., aube | micro #417 |
| E10 | Fogg décide d'emmener Aouda jusqu'à Hong-Kong | décision | XIV | 24 oct. | résumé ch. XIV ; micro #421 |
| E11 | Arrivée à Calcutta « ni en retard ni en avance » | état | XIV | 25 oct., 7 h | micro #432 |
| E12 | Procès pour sacrilège à Calcutta, caution de 2 000 £ | conflit | XV | 25 oct., 8 h 30 | micro #438, #439, #441 |
| E13 | Embarquement sur le Rangoon, une heure avant le départ | déplacement | XV | 25 oct., 11 h | micro #444 |
| E20 | Fogg fait prévenir le révérend Wilson du mariage avec Aouda « pour demain lundi » | décision | XXXV | 21 déc., 20 h 05 (Fogg **croit** être dimanche) | micro #701, #710 |
| E21 | Passepartout découvre qu'on est samedi : un jour a été gagné | **révélation** | XXXVII | 21 déc., 20 h 35 | micro #711 |
| E22 | Fogg entre au Reform-Club à la dernière seconde et gagne | résolution | XXXVI | 21 déc., 20 h 45 | micro #709, #713 |

**Temps de l'histoire et temps du récit.** E22 est **raconté** à la fin du chapitre XXXVI (#709, « Me voici,
messieurs »). Sa cause E21 n'est racontée qu'**ensuite**, en analepse, au chapitre XXXVII (#710, « On se rappelle
qu'à huit heures cinq du soir… »). On a donc `narrative_order(E22) < narrative_order(E21)` mais
`story_order(E21) < story_order(E22)`.

### 5.2 Liens causaux

| Lien | Type | Force | Niveau | Justification et preuve |
|---|---|---|---|---|
| E3 → E5 | REQUIRES | necessary | CANON | Fogg n'est arrêté à Kholby que parce qu'il est dans ce train (#383) |
| E5 → E6 | CAUSES | necessary | CANON | « aviser au moyen de gagner Allahabad » (#384), l'éléphant faute « d'autre monture » (#387) |
| E1 → E6 | ENABLES | facilitating | CANON | « J'ai deux jours d'avance à sacrifier » (#384) : le détour est accepté sans compromettre le programme |
| E6 → E7 | ENABLES | contributive | **INFERENCE** | Le guide coupe par la forêt (résumé ch. XII) ; la rencontre est fortuite. Confiance moyenne |
| E7 → E8 | TRIGGERS | necessary | CANON | « Si nous sauvions cette femme ? » juste après l'explication du guide (#404) |
| E1 → E8 | ENABLES | facilitating | CANON | « J'ai encore douze heures d'avance. Je puis les consacrer à cela. » (#404) |
| E8 → E9 | CAUSES | necessary | CANON | Le sauvetage exécute la décision (#417) |
| E9 → E10 | CAUSES | necessary | CANON | Aouda sauvée doit quitter l'Inde (résumé ch. XIV ; #421) |
| E2 → E12 | CAUSES | necessary | CANON | « violé d'un pied sacrilège le pavé de la pagode de Malebar-Hill » (#441) |
| E4 → E12 | ENABLES | contributive | INFERENCE, **à vérifier** | Fix, resté à Bombay, aurait organisé la plainte : **aucune citation trouvée** dans cet audit. Lien maintenu `proposed` jusqu'à la passe micro |
| E12 → E13 | PREVENTS | contributive | CANON | Le procès menace le départ ; la caution le lève (#444 « Deux mille livres sacrifiées ! ») |
| E10 → E20 | ENABLES | necessary | INFERENCE | Aouda accompagne Fogg jusqu'à Londres : sans sa présence, pas de mariage |
| E20 → E21 | CAUSES | necessary | **CANON, explicite** | « Si vous n'aviez pas eu la pensée de ce mariage, mon domestique ne serait pas allé chez le révérend Samuel Wilson, je n'aurais pas été averti de mon erreur » (#713) |
| E21 → E22 | CAUSES | necessary | CANON | « il ne reste plus que dix minutes ! » (#711) |

Deux points méritent l'attention :
- **E8 a deux conditions dans le même groupe ET** : la rencontre (E7) et la marge de temps (E1).
- **E12 ne dépend pas du sauvetage.** La plainte concerne Bombay et non Pillaji, et le texte insiste sur la
  confusion (#439 : « Il ne s'agit pas de la pagode de Pillaji, mais de la pagode de Malebar-Hill »).

### 5.3 Arcs concernés

| Arc | Type | Événements (rôle) | État |
|---|---|---|---|
| A1 Le pari du tour du monde | quête | E1, E3, E5, E6, E11, E13 (étapes) ; E21 (tournant) ; E22 (résolution) | résolu |
| A2 Fogg, de l'automate à l'homme de cœur | personnage | E8 (tournant : « Quelquefois… quand j'ai le temps ») ; E20 (résolution) | résolu (synopsis : « il apprend la valeur de l'amour ») |
| A3 Fogg et Aouda | relationnel | E7 (mise en place) ; E8, E9 (tournants) ; E10 (étape) ; E20 (résolution) | résolu |
| A4 Fix contre Fogg | conflit | E4, E12, E13 (étapes) | ouvert à ce stade |
| A5 Passepartout, serviteur loyal | personnage | E2 (faute) ; E9 (tournant) ; E21 (sauve le pari) | résolu |

E8 appartient à 3 arcs, E21 à 2. Ce sont les deux meilleurs candidats au **Branching Potential**.

### 5.4 Un état de connaissance : pourquoi le modèle d'état est nécessaire

| Personnage | Après | Sait | Ignore |
|---|---|---|---|
| Fogg | E20 | qu'il a épousé (bientôt) Aouda ; croit être dimanche 22 décembre | qu'il a gagné un jour en allant vers l'est |
| Passepartout | E21 | qu'on est samedi et qu'il reste dix minutes | (rien sur ce point) |

Une branche dans laquelle Fogg se présente au club **avant** E21 serait signalée comme incohérente par le contrôle
de connaissances : il agirait sur une information qu'il n'a pas.

### 5.5 Scénario test : « Et si Phileas Fogg avait manqué son train à Bombay ? »

- **Intervention** : `modify E3`, départ décalé.
- **Paramètre nécessaire** : le texte ne dit pas quand part le train suivant. Le moteur ne l'invente pas, il le
  demande. Hypothèse retenue ici : **+1 jour**.

Résultat de la propagation déterministe (§ 6.5) :

| Événement | Statut | Raison (chaîne explicable) |
|---|---|---|
| E1 | maintenu | antérieur à la divergence ; l'avance passe de 2 jours à 1 |
| E2 | maintenu | antérieur, indépendant |
| E4 | **à revoir** | Fix décide en voyant partir le train ; son choix n'a plus de déclencheur certain |
| E5 | maintenu, décalé (23 oct.) | la voie reste interrompue : cause indépendante du train choisi |
| E6 | maintenu, **incertain** | sa cause (E5) tient, mais l'éléphant (unique, « rares » #387) est-il encore là ? |
| E7 | **compromis** | le sacrifice a lieu « demain, dès la première apparition du jour » (#404) : un jour plus tard, le cortège est passé |
| E8, E9, E10 | **compromis** | E7 est une condition `necessary` de E8 ; aucun autre groupe de conditions |
| E11 | **à risque** | il ne reste au mieux qu'un jour d'avance ; le Rangoon part le 25 à midi (#384) |
| E12 | **maintenu** | E2 tient ; E12 ne dépend pas du sauvetage : c'est la preuve qu'on ne supprime pas aveuglément les descendants |
| E20 | **compromis** | E10 était sa seule condition nécessaire |
| E21 | **compromis, sans chemin alternatif dans le canon** | le texte dit lui-même que sans le mariage Fogg « n'aurait pas été averti » (#713) |
| E22 | **remis en question** | sa seule cause E21 est compromise : la résolution du pari devient l'enjeu des hypothèses |

Arcs touchés : A3 disparaît ; A2 perd son tournant ; A1 voit sa résolution ouverte ; A4 continue (E12 maintenu).

**Trois directions que le générateur d'hypothèses devrait pouvoir proposer** (niveau ALTERNATIVE, illustratif) :
- **A. La course perdue d'un jour.** Fogg rattrape son retard en Asie, mais personne ne l'envoie chez le
  révérend : il se croit battu, alors qu'il a gagné.
- **B. Un autre réveil.** Arrivé après le sacrifice, Fogg ne vit pas le tournant de A2. Un autre événement du
  voyage (à choisir) doit le transformer, ou bien il reste « l'automate ».
- **C. Fix prend l'avantage.** Fogg n'a plus qu'un jour de marge à Calcutta et le procès (maintenu) lui fait
  manquer le Rangoon : la poursuite de Fix change de nature.

### 5.6 Ce que l'exemple enseigne

1. Un résumé n'est **pas une preuve** : deux erreurs sur six chapitres (§ 1.3).
2. Les causalités les plus importantes sont parfois **dites par le texte** (#713). La passe micro doit chercher
   ces énoncés explicites en priorité.
3. **Les conditions AND/OR suffisent** à éviter la suppression aveugle (E12 maintenu, E5 maintenu).
4. Certaines conséquences dépendent d'une **information absente du texte** (l'horaire du train suivant). Le moteur
   doit la demander au lecteur, pas l'inventer.
5. Le **temps de l'histoire** a ici une portée dramatique : le jour gagné est le ressort du dénouement.

### 5.7 Exemple de fiche personnage attendue

> **Passepartout** · *Domestique de Fogg*
> Ancien acrobate en quête d'une vie tranquille, il entre au service de Phileas Fogg et se retrouve entraîné dans
> son tour du monde. Impulsif, il s'attire un procès en entrant chaussé dans une pagode de Bombay. Audacieux et
> loyal, c'est lui qui arrache Mrs. Aouda au bûcher.
> *(`spoiler_chapter` = XIII. Sources : synopsis, résumés ch. X et XIII, relations `aide` et `accompagne`.)*

---

## 6. Schéma PostgreSQL et modèles Rails proposés

*Proposition, pas une migration. Colonnes techniques omises : `id`, horodatages, empreintes de prompt et
`llm_call_id` là où il y a génération.*

### 6.1 Backbone : 9 tables, créées par phase

| Table | Colonnes principales | Contraintes | Phase |
|---|---|---|---|
| `narrative_backbones` | `book_id`, `corpus_version_id`, `graph_version_id`, `pipeline_run_id`, `version`, `status`, `activation_state`, `model`, `prompt_version`, `prompt_sha256`, `stats` jsonb, `finalized_at`, `activated_at` | un seul actif par livre (index unique partiel) ; gelé une fois `finalized` (trigger + `LockedWithParentVersion`) | WI-1a |
| `character_profiles` | `narrative_backbone_id`, `graph_version_id`, `entity_id`, `role_label`, `summary`, `spoiler_chapter`, `sources` jsonb | unique (backbone, entité) ; FK composite (graph_version_id, entity_id) ; `summary` ≤ 600 caractères | WI-1a |
| `narrative_events` | `narrative_backbone_id`, `corpus_version_id`, `stable_key`, `title`, `description`, `event_type`, `chapter_id`, `episode_chunk_id` (macro), `narrative_order`, `story_order`, `story_time_label`, `importance`, `confidence`, `validation_status`, `sources` jsonb, `branching_score`, `branching_factors` jsonb | unique (backbone, `stable_key`), (backbone, `narrative_order`), (backbone, `story_order`) ; CHECK des énumérations ; FK composites (corpus, chapitre) et (corpus, chunk, niveau macro) | WI-1b, **fait** |
| `narrative_participants` | `narrative_backbone_id`, `narrative_event_id`, `graph_version_id`, `entity_id`, `role` (agent, patient, witness, location, object) | unique (événement, entité, rôle) ; FK composites vers un événement du même backbone et une entité du graphe du backbone. `narrative_arc_id` viendra en WI-3 (décision validée) | WI-1b, **fait** |
| `narrative_evidences` | `narrative_backbone_id`, `corpus_version_id`, `narrative_event_id`, `chunk_id` (micro), `quote`, `start_char`, `end_char`, `verdict` (supported, contradicted), `llm_call_id` | citation localisée comme `relation_evidences` (CHECK longueur = offsets). Preuves **textuelles seulement** : l'origine « résumé » est notée dans `narrative_events.sources`. Clé étrangère explicite vers l'événement, pas de lien polymorphe : liens, arcs et états ajouteront la leur (décisions validées) | WI-1b, **fait** |
| `narrative_links` | `narrative_backbone_id`, `source_event_id`, `target_event_id`, `link_type`, `strength`, `assertion`, `condition_group`, `justification`, `confidence`, `validation_status` | source ≠ cible ; unique (source, cible, type) | WI-2 |
| `narrative_arcs` | `narrative_backbone_id`, `stable_key`, `title`, `arc_type`, `status`, `initial_state`, `objective`, `conflicts` jsonb, `evolution`, `resolution`, `confidence`, `validation_status` | | WI-3 |
| `narrative_arc_events` | `narrative_arc_id`, `narrative_event_id`, `role`, `position` | unique (arc, événement) | WI-3 |
| `character_states` | `narrative_backbone_id`, `graph_version_id`, `entity_id` (nul = monde), `from_event_id`, `facets` jsonb, `knowledge` jsonb, `confidence` | unique (backbone, entité, événement) | WI-3 |

### 6.2 What If : 5 tables, propres à chaque lecteur, jamais gelées

| Table | Colonnes principales | Rôle |
|---|---|---|
| `what_if_scenarios` | `user_id`, `book_id`, `narrative_backbone_id`, `title`, `premise`, `status`, `current_branch_id` | Scénario. Conserve la version de Backbone utilisée |
| `what_if_branches` | `what_if_scenario_id`, `parent_branch_id` (arbre), `title`, `summary`, `hypotheses` jsonb (les 3 proposées), `chosen_hypothesis` (index), `impact` jsonb (résultat de propagation, recalculable), `status`, `position` | Branche et sous-branches (cascade) |
| `what_if_interventions` | `what_if_branch_id`, `position`, `category` (personnage, événement, lieu, chronologie, information, règle, libre), `operation` (remove, modify, add, delay, advance, reveal, swap), `target_event_id`, `target_entity_id`, `reader_text`, `parameters` jsonb, `interpreted` jsonb | Intervention explicite, **insertion seule** (WhatIfDivergence de la spec) |
| `what_if_events` | `what_if_branch_id`, `canon_event_id` (nul = nouvel événement), `status` (modified, removed, compromised, uncertain, added), `title`, `description`, `story_order` (décimal, pour s'insérer entre deux événements du canon), `origin` (propagation, hypothèse, lecteur, génération), `reasons` jsonb | **Surcouche** : un événement du canon sans ligne est hérité tel quel, donc aucune duplication |
| `what_if_artifacts` | `what_if_scenario_id`, `what_if_branch_id`, `kind` (narrative, timeline, fate_map, tree, document), `title`, `content`, `payload` jsonb, `model`, `input_sha256`, `cost_usd` | Productions. `input_sha256` évite de régénérer à l'identique |

La chronologie d'une branche se calcule ainsi : événements du canon, puis surcouches de chaque ancêtre, puis
surcouche de la branche, la plus proche l'emportant. **Le canon n'est jamais modifié.**

### 6.3 Modifications de tables existantes (contraintes uniquement)

| Table | Changement | Pourquoi |
|---|---|---|
| `pipeline_runs` | `kind` += `narrative_build` | run du pipeline narratif |
| `llm_calls` | `purpose` += `narrative_extraction`, `narrative_verification`, `character_profile` | traçabilité des appels |
| `ai_spend_entries` | `purpose` += les 3 ci-dessus (scope `pipeline`) et `what_if_analysis`, `what_if_generation` ; `scope` += `what_if` ; colonne `what_if_scenario_id` (FK) ; contrainte `ase_scope_purpose` réécrite | aujourd'hui le scope `conversation` **exige** un `chat_id` ; un scénario n'est pas un chat |

### 6.4 Ce qui n'est pas proposé, et pourquoi

| Écarté | Raison |
|---|---|
| Type `event` dans `entities` ou prédicats causaux dans le KG | Le KG est gelé par version et sert le chat. Le mélanger avec l'interprétation narrative brouillerait CANON et INFERENCE, et changerait l'empreinte du prompt KG, donc obligerait à reconstruire les graphes |
| Table `NarrativeCondition` | Remplacée par `narrative_links.condition_group` (§ 4.2) |
| Réutiliser `artefacts` ou `chats.mode = 'alternative'` | `artefacts` est vide et liée à un chat ; un scénario a une structure (branches, surcouche) qu'un fil de messages ne porte pas. Les histoires alternatives existantes restent consultables, comme le type « Dans la tête de… » aujourd'hui |
| Neo4j ou autre base de graphe | Quelques centaines d'événements et de liens par livre : parcours en Ruby en mémoire, ou CTE récursive, largement suffisants |
| Nouveaux résumés méso | Voir § 3.1 |

### 6.5 Services et modèles Rails

```
app/models/narrative_backbone.rb, narrative_event.rb, narrative_link.rb, narrative_arc.rb, …   (LockedWithParentVersion)
app/models/what_if_scenario.rb, what_if_branch.rb, what_if_intervention.rb, what_if_event.rb, what_if_artifact.rb

app/services/roman/narrative/
  builder.rb               orchestrateur idempotent (comme Roman::Pipeline) : étapes reprises là où elles s'arrêtent
  prompt.rb                prompts, schémas JSON, empreinte (comme KnowledgeGraph::Prompt)
  profile_writer.rb        fiches personnages                                 (LLM, 1 appel par personnage)
  macro_pass.rb            événements structurants et arcs candidats            (LLM)
  episode_pass.rb          événements par chapitre et liens candidats           (LLM)
  evidence_pass.rb         vérification sur micro-chunks, citations             (LLM + localisation Ruby)
  consolidator.rb          dédoublonnage, AliasResolver, ordres, PRECEDES       (Ruby)
  arc_builder.rb, state_builder.rb                                              (LLM)
  branching_scorer.rb      Branching Potential                                  (Ruby)
app/services/roman/what_if/
  intervention_parser.rb   hypothèse libre → événement(s) cible et opération    (LLM, 1 appel)
  propagator.rb            propagation AND/OR, statuts et raisons               (Ruby pur)
  coherence_checker.rb     temps, connaissances, conditions                     (Ruby pur)
  hypothesis_generator.rb  3 directions à partir de l'impact et des états       (LLM, 1 appel)
  narrator.rb              récit à partir de l'ÉTAT DE LA BRANCHE               (LLM, 1 appel par chapitre)
app/jobs/roman/build_backbone_job.rb   enchaîné après l'activation du graphe (Roman::Pipeline#finished)
```

**Algorithme du `Propagator`** (Ruby pur, testé sur l'exemple du § 5 comme jeu de référence) :
1. Les interventions fixent l'état de départ : événements retirés ou modifiés.
2. Les événements sont parcourus dans `story_order` à partir de la divergence. Pour chacun, on évalue ses
   groupes de conditions :
   - **maintenu** si un groupe est satisfait ;
   - **compromis** si tous les groupes sont rompus par un lien `necessary` ;
   - **incertain** si seuls des liens `contributive` ou `facilitating` sont rompus ;
   - un lien `PREVENTS` dont la source est retirée rend **possible** la cible `ALTERNATIVE_TO`.
3. « Compromis » n'est **jamais** « supprimé ». La suppression est une décision du lecteur ou d'une hypothèse
   choisie, enregistrée dans `what_if_events`.
4. Chaque statut garde sa chaîne de raisons (ids des liens et justifications) : c'est ce qui est montré
   **avant** toute narration.

---

## 7. Traitements LLM et coût estimé

Hypothèses : `gpt-4o-mini` (0,15 $ / 0,60 $ par million de jetons, `config/roman_ai.yml`) et environ
3,5 caractères par jeton.

| Étape | Appels (pilote) | Jetons par appel (entrée / sortie) | Pilote | 14 livres (≈ ×20) |
|---|---:|---|---:|---:|
| Fiches personnages (≥ 5 mentions) | 30 | 2 700 / 200 | 0,02 $ | 0,40 $ (766 fiches) |
| Passe macro | 1 à 3 | 23 000 / 5 000 | 0,01 $ | 0,15 $ |
| Passe méso (épisodes) | 38 | 3 200 / 1 500 | 0,05 $ | 1,10 $ |
| Passe micro (vérification) | ≈ 130 | 2 500 / 700 | 0,10 $ | 2,00 $ |
| Arcs | ≈ 13 | 5 000 / 1 200 | 0,02 $ | 0,40 $ |
| États des personnages (13 principaux) | 13 | 8 000 / 2 000 | 0,03 $ | 0,60 $ |
| Consolidation, PRECEDES, Branching Potential | 0 (Ruby) | | 0 | 0 |
| **Total, avec une marge de 1,5** | | | **≈ 0,35 $** | **≈ 7 $** |

- **Ordre de grandeur** : c'est comparable à l'enrichissement existant (≈ 0,25 $ pour le pilote). Le budget
  actuel (`etape4-validation`, plafond de 35 $) a consommé environ 5,8 $.
- **Reprise sans repayer** : le cache de la passerelle rejoue les réponses déjà payées. Une nouvelle version du
  Backbone ne coûte que les étapes dont le prompt change.
- **What If, en usage** : environ 0,01 $ par scénario jusqu'au premier récit, puis environ 0,003 $ par chapitre
  supplémentaire. La propagation est gratuite (Ruby).
  - interprétation d'une hypothèse libre : ≈ 0,001 $ ;
  - trois hypothèses : ≈ 0,003 $ ;
  - premier récit : ≈ 0,003 $.
- **Risque modèle** : la passe méso (causalités) est la plus exigeante. On mesure d'abord le taux de faux
  positifs avec `gpt-4o-mini` sur le pilote. S'il est trop élevé, on passe **cette seule passe** à un modèle plus
  fort, à chiffrer et à ajouter à `roman_ai.yml` : le surcoût resterait de l'ordre de quelques dollars pour le
  pilote.
- **Non-fiction** : Sapiens (et tout essai) est exclu du Backbone, faute d'intrigue à modéliser.

---

## 8. Découpage des phases

Chaque phase se termine par un **rapport** (format de la spec, § 18) et une **validation humaine sur le pilote**
avant de passer à la suivante. Chaque phase qui crée des tables commence par une migration **soumise à
validation**.

| Phase | Contenu | Livrables vérifiables | Taille |
|---|---|---|---|
| **WI-0** | Audit et architecture (ce document) | Décisions du § 9 | fait |
| **WI-1a** | **Fiches personnages** et infrastructure du Backbone : tables `narrative_backbones` et `character_profiles`, contraintes du § 6.3, `Narrative::Builder` et `ProfileWriter`, chaînage après le graphe, affichage dans la fiche entité de l'Explorer (repli `EntityPortrait`), ajout à Transfer et Purge | 30 fiches du pilote et celles d'Alice relues ; tests sans appel API ; parcours Explorer vérifié avec et sans marque-page | M |
| **WI-1b** | **Event Registry** : passes macro et méso, consolidation, passe micro pour les événements ; page d'inspection **interne** (admin) | Chronologie complète du pilote ; les 16 événements du § 5.1 retrouvés ; erreurs du § 1.3 corrigées | L, **fait** : voir [NARRATIVE_BACKBONE_WI1B.md](NARRATIVE_BACKBONE_WI1B.md) |
| **WI-2** | **Graphe causal** : liens, forces, groupes AND/OR, vérification micro, `PRECEDES` calculé | Benchmark sur 10 événements majeurs (causes, conditions, dépendants) ; taux de faux positifs mesuré sur un jeu de référence annoté (qui part du § 5.2) | L |
| **WI-3** | **Arcs et états** | Les 5 arcs du § 5.3 retrouvés ; états de connaissance de Fogg et Passepartout au dénouement | M |
| **WI-4** | **Consolidation et version** : finalisation, activation, Branching Potential, contrôles de cohérence | Backbone du pilote finalisé ; les 10 meilleurs points de divergence relus | M |
| **WI-5** | **What If MVP** : tables `what_if_*`, `Propagator`, `HypothesisGenerator`, `Narrator` ; parcours en 4 étapes (divergence, comprendre, conséquences, créer) ; reprise dans « Mon univers » (`UniverseActivity`) ; nouvelle entrée de la barre de navigation | Scénario « Fogg manque son train » de bout en bout ; propagation identique au § 5.5 (test automatisé) ; sauvegarde et reprise | L |
| **WI-6** | Cascade, arbre, comparaison canon / alternative, Fate Map, Timeline, documents | Selon priorités | L |

Ensuite seulement : généralisation aux 13 autres livres (≈ 7 $), puis *Le Comte de Monte-Cristo* (absent du
catalogue à ce jour) pour les causalités multiples et les secrets.

---

## 9. Ambiguïtés et décisions à valider

1. **Passes réaffectées** (§ 3.1) : synopsis et chapitres pour « macro », épisodes pour « méso », micro-chunks pour
   les preuves. Pas de nouveaux résumés méso. *Recommandé.*
2. **Le Backbone est ancré sur une version de graphe** et il est versionné et gelé comme elle. Un livre retraité
   (nouveau graphe) reçoit un nouveau Backbone ; les scénarios existants gardent l'ancien. *Recommandé.*
3. **Conditions AND/OR** portées par `condition_group`, et **un état = l'événement qui l'a produit** (§ 4.2). Le
   modèle est plus simple, mais moins expressif pour les conditions purement psychologiques. *Recommandé pour le
   MVP.*
4. **Fiches personnages** :
   - (a) **première étape** du pipeline narratif (WI-1a), avant les événements. *Recommandé* ;
   - (b) seuil de 5 mentions ;
   - (c) une seule fiche « livre entier », avec repli sur `EntityPortrait` quand le marque-page est actif et que
     la fiche le dépasse. Une fiche « sans spoiler » générée séparément doublerait le coût (il resterait minime).
5. **Disponibilité** : un livre reste « prêt » (Chat, Explorer) sans attendre son Backbone. Le What If apparaît
   quand le Backbone est actif. *Recommandé* : ne pas retarder la disponibilité d'un livre pour une fonction
   optionnelle.
6. **Contraintes existantes à modifier** (§ 6.3) sur `pipeline_runs`, `llm_calls` et `ai_spend_entries`, avec un
   nouveau scope budgétaire `what_if`.
7. **Le What If remplace « Changer l'histoire »** (chat `alternative`) pour les nouvelles histoires. Les anciennes
   restent consultables. L'entrée « What If » de la barre de navigation pointe vers le nouveau module à partir de
   WI-5.
8. **Conflit de style.** La spec (§ 9) demande « dark premium, accent violet #7C3AED, Lucide ». CLAUDE.md (§ 2.3)
   impose de **conserver le style existant** (l'app utilise Font Awesome et sa palette actuelle). *Proposé :*
   CLAUDE.md prévaut. Le What If réutilise les composants existants.
9. **Paramètres manquants dans le texte** (l'horaire du train suivant, par exemple) : le moteur les **demande au
   lecteur** au lieu de les supposer. Cela ajoute une interaction, mais respecte « l'IA suggère, le lecteur
   décide ».
10. **Validation humaine** : qui annote le jeu de référence du benchmark (≈ 10 événements majeurs du pilote, avec
    causes, conditions et dépendants) ? Sans lui, le taux de faux positifs n'est pas mesurable.
11. **Pilote secondaire** : *Le Comte de Monte-Cristo* n'est pas au catalogue. Faut-il l'importer, ou prendre
    *Fondation* (déjà traité) comme deuxième banc d'essai ?

---

## 10. Risques et limites connus

- **Qualité des résumés.** Toute la passe méso repose sur des résumés qui contiennent des erreurs (§ 1.3).
  - La passe micro les corrige pour ce qui est vérifié.
  - Un événement **absent** des résumés reste invisible. La couverture est mesurée en WI-1b en comparant aux
    chapitres.
- **Livres au découpage défaillant** (Prime Time, Wool…, voir STRUCTURE_LIVRES.md). Leurs chapitres et résumés
  sont faux tant qu'ils ne sont pas retraités, et leur Backbone le serait aussi. Ils sont à exclure jusqu'au
  retraitement.
- **Bruit du KG** : 710 « personnages » pour Return of the King, relations fausses comme `parie_avec` (§ 1.3). Le
  Backbone n'utilise le KG que pour **résoudre les identités**, jamais comme source de causalité.
- **Temps de l'histoire** : il est reconstruit à partir de repères textuels. Pour un roman sans dates explicites,
  `story_order` restera approximatif et l'interface le dira.
- **Stabilité des `stable_key` entre versions** : leur correspondance est heuristique. Migrer un scénario vers un
  nouveau Backbone est hors MVP.
- **Fidélité des générations What If** : le `Narrator` ne reçoit que l'état de la branche et des passages pour le
  ton. Ses productions sont toujours étiquetées ALTERNATIVE et jamais injectées dans le contexte du Chat.
