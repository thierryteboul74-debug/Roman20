# ROMAN 2.0 — BRIEF AGENT CODEUR

## Conception et développement du Narrative Backbone & du module What-if

**Nature du chantier :** nouvelle capacité d'intelligence narrative
**Priorité architecturale :** haute
**Objectif :** permettre au lecteur de comprendre, manipuler et prolonger l'univers narratif d'un roman en construisant des scénarios alternatifs cohérents avec l'œuvre originale.

---

# 1. CONTEXTE ET VISION PRODUIT

Roman 2.0 est une application qui transforme l'expérience de lecture en permettant au lecteur d'explorer, de comprendre et d'interagir avec l'univers d'un roman.

L'application dispose déjà d'une chaîne d'ingestion et d'enrichissement du corpus littéraire, comprenant notamment :

- Les textes sources des romans.

- Des chunks à plusieurs niveaux : micro, méso et macro.

- Des embeddings et des capacités de recherche RAG.

- Des résumés à différents niveaux.

- Un Knowledge Graph comprenant les principales entités : personnages, lieux, événements et relations.

- Des références permettant de retrouver les passages sources.


Le présent chantier vise à exploiter cette matière existante pour franchir une nouvelle étape : passer d'une compréhension des éléments constitutifs du roman à une compréhension de sa structure narrative profonde.

Nous souhaitons développer un module What-if complet, permettant au lecteur d'imaginer et de construire des histoires alternatives à partir du roman original.

Exemple :

« Et si Edmond Dantès n'avait jamais été emprisonné ? »

L'objectif ne consiste pas simplement à demander à un LLM de générer une suite alternative à partir d'un prompt.

Pour produire des scénarios cohérents, Roman 2.0 doit préalablement comprendre :

- La succession des événements majeurs.

- Les relations de causalité entre ces événements.

- Les conditions qui rendent certains événements possibles.

- Les motivations et décisions des personnages.

- Les arcs narratifs principaux et secondaires.

- Les dépendances entre événements et arcs narratifs.

- Les transformations des personnages et de leurs relations.

- Les points de bifurcation potentiels de l'histoire.


Cette compréhension constitue une nouvelle couche d'intelligence narrative : le **Narrative Backbone**.

Le Narrative Backbone est le socle structurel sur lequel reposera le moteur What-if.

Il doit également être conçu comme un composant autonome, réutilisable par les autres fonctionnalités de Roman 2.0.

---

# 2. OBJECTIFS DU CHANTIER

Le chantier comprend deux grands sous-ensembles.

## A. Construire le Narrative Backbone

Produire une représentation structurée, documentée et exploitable de la logique narrative du roman.

Cette représentation doit permettre de répondre à des questions telles que :

- Que s'est-il passé ?

- Dans quel ordre ?

- Pourquoi cet événement s'est-il produit ?

- Quels personnages ont contribué à le provoquer ?

- Quelles conditions étaient nécessaires ?

- Quels événements en dépendent ?

- Quels arcs narratifs sont concernés ?

- Comment les personnages évoluent-ils ?

- Quelles autres évolutions auraient été possibles ?


## B. Construire le module What-if

Permettre au lecteur de :

1. Découvrir des possibilités de divergence proposées par Roman 2.0.

2. Choisir un événement, un personnage, un lieu ou une situation.

3. Introduire une modification dans l'histoire.

4. Explorer les conséquences de cette modification.

5. Choisir parmi plusieurs trajectoires alternatives.

6. Modifier successivement plusieurs événements.

7. Construire un ou plusieurs scénarios alternatifs.

8. Générer une nouvelle narration cohérente.

9. Sauvegarder et prolonger son travail.

10. Produire des artefacts narratifs exploitables et partageables.


Le What-if doit être une véritable expérience interactive de co-création narrative.

**Principe directeur : l'IA suggère, le lecteur décide.**

---

# 3. ARCHITECTURE CONCEPTUELLE CIBLE

Ne pas remplacer les composants existants.

Construire une nouvelle couche d'enrichissement qui exploite les données déjà disponibles.

L'architecture cible comporte cinq niveaux.

## Niveau 1 — Source Layer

Matière première du roman :

- Texte original.

- Chunks micro.

- Chunks méso.

- Chunks macro.

- Résumés.

- Embeddings.

- Références aux passages sources.


Ce niveau constitue la source documentaire de référence.

## Niveau 2 — Knowledge Layer

Knowledge Graph existant :

- Personnages.

- Lieux.

- Événements déjà identifiés.

- Objets.

- Relations entre entités.

- Temporalité.

- Informations contextuelles.


Ce niveau décrit les éléments qui composent l'univers du roman.

## Niveau 3 — Narrative Backbone

Nouvelle couche à construire.

Elle comprend quatre représentations complémentaires :

1. Event Graph.

2. Causal Dependency Graph.

3. Narrative Arc Graph.

4. Character & World State Model.


Ces représentations doivent partager des identifiants cohérents et référencer les données du Knowledge Layer.

## Niveau 4 — Counterfactual Engine

Moteur de simulation narrative :

- Sélection d'un point de divergence.

- Introduction d'une intervention.

- Identification des événements affectés.

- Propagation des conséquences.

- Réévaluation des conditions et dépendances.

- Construction de trajectoires alternatives.

- Gestion de plusieurs branches.

- Contrôle de cohérence.


## Niveau 5 — Creative Layer

Couche de production narrative :

- Scénarios alternatifs.

- Résumés.

- Nouveaux arcs narratifs.

- Chapitres.

- Chronologies alternatives.

- Fiches personnages alternatives.

- Arbres de possibilités.

- Livres dérivés.


---

# 4. SPÉCIFICATION DU NARRATIVE BACKBONE

Le Narrative Backbone doit représenter quatre dimensions complémentaires.

## 4.1 Event Graph — Graphe des événements

L'objectif est de reconstruire la chronologie structurante du roman.

Chaque événement doit être identifié et décrit de manière normalisée.

Attributs recommandés :

|Champ|Description|
|---|---|
|id|Identifiant stable|
|book_id|Roman concerné|
|title|Nom court de l'événement|
|description|Description détaillée|
|event_type|Rencontre, décision, révélation, conflit, déplacement, etc.|
|actors|Personnages impliqués|
|location_id|Lieu associé|
|story_time|Position temporelle dans le récit|
|narrative_order|Position dans l'ordre de narration|
|importance|Importance narrative|
|source_chunk_ids|Références documentaires|
|arc_ids|Arcs narratifs concernés|
|confidence|Confiance de l'extraction|
|validation_status|Statut de validation|

Distinguer impérativement :

- Le temps de l'histoire : quand l'événement se produit dans l'univers fictif.

- Le temps du récit : quand l'événement est raconté au lecteur.


Cette distinction est importante pour les romans comportant des retours en arrière, des révélations différées ou des intrigues parallèles.

L'Event Graph doit permettre de visualiser et de reconstruire les principales séquences narratives.

## 4.2 Causal Dependency Graph — Graphe causal

C'est la dimension fondamentale pour le What-if.

Il faut distinguer une simple succession chronologique d'une véritable relation causale.

Relations à prendre en charge :

|Relation|Signification|
|---|---|
|CAUSES|Contribue directement à provoquer|
|ENABLES|Rend possible|
|REQUIRES|Nécessite une condition|
|PREVENTS|Empêche un événement|
|MOTIVATES|Motive une décision|
|TRIGGERS|Déclenche un événement|
|PRECEDES|Précède chronologiquement|
|ALTERNATIVE_TO|Représente une possibilité alternative|

Chaque relation causale doit pouvoir contenir :

- Événement source.

- Événement cible.

- Type de relation.

- Justification narrative.

- Références aux chunks sources.

- Degré de confiance.

- Statut de validation.

- Éventuelles conditions associées.


Il faut notamment distinguer :

**Cause nécessaire :** sans cette condition, l'événement ne peut pas se produire dans le modèle retenu.

**Cause contributive :** elle participe à la réalisation de l'événement sans être indispensable à elle seule.

**Condition facilitatrice :** elle rend l'événement plus probable ou plus facile.

**Cause alternative :** un autre mécanisme pourrait produire le même résultat.

Ne jamais assimiler automatiquement deux événements successifs à une relation causale.

### Gestion des conditions AND / OR

Le modèle doit permettre de représenter les conditions nécessaires à un événement.

Exemple :

La découverte du trésor par Edmond nécessite plusieurs éléments :

- Rencontre avec Faria.

- Transmission de l'information.

- Évasion.

- Accès au trésor.


Certains événements peuvent nécessiter plusieurs conditions simultanées (AND).

D'autres peuvent être atteints par plusieurs chemins alternatifs (OR).

Cette représentation est essentielle pour éviter qu'une modification d'un événement entraîne systématiquement la suppression de tous ses descendants.

Le moteur devra réévaluer les conditions de réalisation de chaque événement affecté.

## 4.3 Narrative Arc Graph — Graphe des arcs narratifs

Un arc narratif représente une trajectoire d'évolution, et non une simple séquence d'événements.

Le système doit identifier :

- Les arcs de personnages.

- Les arcs relationnels.

- Les arcs de conflits.

- Les arcs de quête ou d'objectif.

- Les arcs de mystère et de révélation.

- Les arcs secondaires.

- Les arcs collectifs ou politiques lorsque pertinents.


Chaque arc doit comporter :

|Attribut|Description|
|---|---|
|id|Identifiant|
|title|Nom de l'arc|
|arc_type|Type d'arc|
|protagonist_ids|Personnages concernés|
|initial_state|Situation initiale|
|objective|Objectif ou enjeu|
|conflicts|Conflits principaux|
|turning_points|Événements charnières|
|evolution|Évolution de l'arc|
|resolution|Résolution ou absence de résolution|
|event_ids|Événements associés|
|source_refs|Références documentaires|
|confidence|Niveau de confiance|

Le modèle doit permettre de comprendre comment un événement contribue simultanément à plusieurs arcs.

Exemple : la rencontre entre Edmond et Faria est à la fois :

- Un événement chronologique.

- Une conséquence de l'emprisonnement.

- Un tournant de l'arc d'Edmond.

- Le déclencheur d'une nouvelle trajectoire.


Les arcs doivent pouvoir être incomplets, ouverts ou interrompus. Ne pas imposer artificiellement une résolution à chaque arc.

## 4.4 Character & World State Model

Le système doit pouvoir représenter l'état d'un personnage ou d'une situation à différents moments du roman.

Pour un personnage :

- Situation personnelle.

- Objectifs.

- Motivations.

- Connaissances.

- Secrets connus ou ignorés.

- Relations avec les autres personnages.

- Ressources disponibles.

- Position sociale ou politique.

- État physique ou situationnel lorsque pertinent.


Pour l'univers :

- Situation politique.

- Situation géographique.

- État des conflits.

- Disponibilité des ressources.

- Contexte historique et social.

- État des lieux importants.


Cette représentation est nécessaire pour vérifier qu'une branche alternative reste cohérente.

Exemple : un personnage ne peut pas agir en fonction d'un secret qu'il n'a pas encore découvert.

Il faut donc pouvoir suivre l'évolution des connaissances et des motivations au fil du récit.

---

# 5. CONSTRUCTION DU NARRATIVE BACKBONE À PARTIR DES DONNÉES EXISTANTES

Il est impératif de réutiliser les données déjà produites par le pipeline d'ingestion et d'enrichissement.

Ne pas relancer l'intégralité du traitement documentaire.

Le nouveau chantier doit être un pipeline d'enrichissement indépendant, alimenté par les données existantes.

## 5.1 Stratégie d'extraction : Macro → Méso → Micro

### Passe 1 — Macro : structure globale

Utiliser les résumés macro pour identifier :

- Les grandes phases du récit.

- Les événements structurants.

- Les arcs principaux.

- Les grandes transformations.

- Les principaux conflits.

- Les dénouements.


Livrable : liste des événements majeurs et des arcs narratifs candidats.

### Passe 2 — Méso : séquences narratives

Utiliser les résumés méso pour :

- Décomposer les grandes phases en séquences.

- Identifier les événements intermédiaires.

- Identifier les décisions et motivations.

- Reconstruire les enchaînements.

- Identifier les relations entre événements.


Livrable : registre consolidé des événements et premières relations causales.

### Passe 3 — Micro : preuves et justifications

Utiliser les chunks micro pour :

- Vérifier les événements.

- Justifier les causalités.

- Identifier les motivations explicites.

- Vérifier les décisions.

- Identifier les informations connues par les personnages.

- Retrouver les passages qui démontrent une relation.

- Documenter les contradictions éventuelles.


Livrable : relations causales documentées et références textuelles.

### Consolidation

Les trois passes doivent être consolidées dans un registre canonique.

Il faut notamment :

- Détecter les doublons d'événements.

- Fusionner les descriptions d'un même événement.

- Conserver les références aux différentes sources.

- Résoudre les identités des personnages grâce au KG existant.

- Éviter les relations redondantes.

- Identifier les informations manquantes.

- Conserver les niveaux de confiance.

- Permettre une validation humaine.


L'extraction doit être structurée et reproductible.

Ne pas demander au LLM de reconstruire toute l'histoire à partir de centaines de chunks indépendants sans stratégie de consolidation.

---

# 6. IDENTIFICATION DES POINTS DE BIFURCATION

Le Narrative Backbone doit permettre d'identifier les événements présentant un potentiel élevé de divergence.

Un événement peut être considéré comme un candidat intéressant lorsqu'il :

- Modifie significativement la trajectoire d'un personnage.

- Conditionne plusieurs événements ultérieurs.

- Intervient dans plusieurs arcs narratifs.

- Repose sur une décision ou une circonstance qui aurait pu être différente.

- Produit des conséquences importantes.

- Ouvre des possibilités narratives alternatives.


Construire un indicateur de Branching Potential.

Critères à prendre en compte :

|Critère|Question|
|---|---|
|Centralité causale|Combien d'événements dépendent de celui-ci ?|
|Importance narrative|Est-il structurant pour l'intrigue ?|
|Multiplicité des arcs|Combien d'arcs sont concernés ?|
|Alternatives plausibles|Existait-il d'autres possibilités ?|
|Propagation|Combien de conséquences seraient affectées ?|

Le score doit être explicable et configurable.

Ne pas le présenter comme une vérité objective.

Le système devra pouvoir proposer automatiquement au lecteur les événements les plus intéressants à modifier.

Objectif UX : proposer une sélection de 5 à 10 points de divergence pertinents, plutôt que demander au lecteur de trouver seul une idée.

---

# 7. SPÉCIFICATION DU MODULE WHAT-IF

Le What-if doit être une fonctionnalité à part entière dans Roman 2.0, avec une identité, un parcours utilisateur et une gestion de ses propres artefacts.

Trois modes complémentaires sont attendus.

## Mode 1 — DÉCOUVRIR

L'IA propose des hypothèses alternatives à partir du Narrative Backbone.

Exemples :

- Et si ce personnage avait survécu ?

- Et si cette rencontre n'avait jamais eu lieu ?

- Et si cette décision avait été différente ?

- Et si un secret avait été découvert plus tôt ?

- Et si deux événements avaient été inversés ?


Les propositions doivent être contextualisées et reliées aux événements du roman.

Chaque proposition doit expliquer brièvement pourquoi elle constitue un point de divergence intéressant.

## Mode 2 — EXPÉRIMENTER

Le lecteur sélectionne un point de divergence et construit une hypothèse.

Le système doit proposer plusieurs catégories :

1. Personnage : décision différente, survie, disparition, rencontre, changement de motivation.

2. Événement : événement supprimé, modifié ou remplacé.

3. Lieu : déplacement d'une rencontre ou d'une aventure.

4. Chronologie : événement avancé, retardé ou inversé.

5. Information : secret découvert plus tôt, information cachée ou révélée.

6. Règles de l'univers : technologie, contexte politique, règles sociales ou autres conditions modifiées.


Le lecteur doit également pouvoir formuler une hypothèse libre.

Exemple :

« Et si Edmond Dantès n'avait jamais été emprisonné ? »

Le système doit ensuite :

1. Identifier l'événement original.

2. Identifier la modification demandée.

3. Vérifier la compatibilité avec les informations connues.

4. Identifier les événements dépendants.

5. Identifier les arcs narratifs concernés.

6. Déterminer les conséquences directes.

7. Identifier les conséquences indirectes.

8. Proposer plusieurs évolutions alternatives.


## Mode 3 — CRÉER

Le lecteur choisit une direction et transforme l'exploration en nouvelle histoire.

Fonctionnalités :

- Développer une branche narrative.

- Ajouter de nouvelles divergences.

- Modifier les conséquences proposées.

- Combiner plusieurs hypothèses.

- Générer des chapitres.

- Développer les nouveaux personnages et leurs motivations.

- Construire une nouvelle chronologie.

- Définir une fin alternative.

- Sauvegarder et reprendre le scénario.


La génération narrative doit toujours s'appuyer sur l'état courant de la branche, et non uniquement sur le prompt initial.

---

# 8. MÉCANIQUE DU COUNTERFACTUAL ENGINE

C'est le moteur central du What-if.

Il ne doit pas être réduit à un appel LLM demandant de raconter une histoire.

Il doit exploiter explicitement le Narrative Backbone.

## Étape 1 — Intervention

Le lecteur introduit une modification.

Exemple :

Edmond ne passe jamais par le château d'If.

L'intervention doit être enregistrée comme une modification explicite du scénario alternatif.

## Étape 2 — Identification du périmètre affecté

Le moteur identifie :

- Les événements directement concernés.

- Les événements dépendants.

- Les conditions devenues invalides.

- Les arcs concernés.

- Les personnages dont la trajectoire change.

- Les relations susceptibles d'être modifiées.


## Étape 3 — Propagation des conséquences

Le moteur analyse les conséquences en suivant le graphe causal.

Il ne doit pas supprimer aveuglément tous les descendants d'un événement.

Il doit réévaluer les conditions de réalisation de chaque événement.

Exemple :

Si Edmond n'est jamais emprisonné :

- La rencontre avec Faria ne se produit probablement pas.

- La transmission de l'information sur le trésor devient incertaine ou impossible dans cette branche.

- L'évasion du château d'If disparaît.

- La transformation en Comte de Monte-Cristo est remise en question.

- Les arcs de Mercédès, Fernand et Danglars peuvent évoluer différemment.


Attention : les conséquences ne doivent pas être considérées automatiquement comme certaines.

Le moteur doit pouvoir proposer plusieurs chemins.

## Étape 4 — Génération des hypothèses alternatives

Pour chaque divergence importante, proposer idéalement trois directions narratives distinctes.

Exemple :

A. Une vie heureuse : Edmond épouse Mercédès.

B. Une vengeance différente : Edmond découvre la trahison sans passer par le château d'If.

C. Une autre destinée : Edmond quitte Marseille et construit une vie indépendante.

Chaque hypothèse doit comporter :

- Une description.

- Les événements affectés.

- Les personnages concernés.

- Les arcs narratifs impactés.

- Les conséquences directes.

- Les conséquences indirectes.

- Les éventuelles incohérences.

- Son degré de plausibilité narrative.


Le lecteur choisit ensuite une hypothèse, la modifie ou en combine plusieurs.

## Étape 5 — Construction d'une branche

Une branche alternative doit conserver :

- Son point de divergence.

- Les interventions successives.

- Les événements hérités du canon.

- Les événements modifiés.

- Les événements supprimés dans cette branche.

- Les nouveaux événements.

- Les arcs narratifs alternatifs.

- Les états des personnages.

- Les références aux éléments du canon.


## Étape 6 — Nouvelles divergences en cascade

Le lecteur doit pouvoir modifier une conséquence produite par une première divergence.

Exemple :

1. Edmond n'est jamais emprisonné.

2. Il épouse Mercédès.

3. Le lecteur décide que Fernand cherche malgré tout à se venger.

4. Roman 2.0 propose deux ou trois nouvelles directions.

5. Le lecteur crée plusieurs sous-branches.


Le système doit donc gérer un arbre de scénarios et des branches imbriquées.

---

# 9. INTERFACE UTILISATEUR — EXPÉRIENCE WHAT-IF

Créer un véritable écran dédié, cohérent avec l'identité visuelle de Roman 2.0.

Direction artistique souhaitée :

- Dark premium.

- Minimaliste.

- Élégante.

- Dominante noire et blanche.

- Accent violet #7C3AED.

- Utilisation de Lucide.

- Pas de surcharge visuelle.

- Visualisations lisibles et interactives.


## 9.1 Écran d'accueil

Titre proposé :

« Et si l'histoire avait été différente ? »

Trois points d'entrée :

- Partir d'une idée libre.

- Explorer les possibilités proposées par Roman 2.0.

- Modifier un événement du roman.


Afficher également les scénarios déjà créés par le lecteur.

## 9.2 Écran de création

L'écran doit guider le lecteur dans le choix d'une divergence.

Présenter :

- Les catégories de modification.

- Les événements majeurs du roman.

- Les personnages.

- Les lieux.

- Les points de bifurcation suggérés.

- Un champ de formulation libre.


Il doit être possible de rechercher un événement ou un personnage.

## 9.3 Écran d'exploration des conséquences

Avant de générer une nouvelle histoire, présenter les conséquences identifiées.

Afficher notamment :

- Les événements affectés.

- Les personnages concernés.

- Les arcs narratifs modifiés.

- Les changements de chronologie.

- Les nouvelles possibilités.

- Les incertitudes et contradictions éventuelles.


Permettre au lecteur de choisir une direction.

## 9.4 Visualisation de l'arbre narratif

Créer une représentation interactive des branches.

Chaque nœud représente :

- Un événement.

- Une divergence.

- Une décision du lecteur.

- Une conséquence importante.


Les connexions représentent les relations entre les différentes étapes.

Le lecteur doit pouvoir :

- Naviguer entre les branches.

- Sélectionner une branche.

- Reprendre un scénario à un nœud précis.

- Créer une nouvelle divergence.

- Comparer deux trajectoires.


Ne pas chercher à afficher tout le graphe simultanément si cela nuit à la lisibilité.

## 9.5 Comparaison Canon / Alternative

Fonctionnalité importante.

Permettre de comparer :

- La chronologie originale.

- La chronologie alternative.

- Le destin des personnages.

- Les relations modifiées.

- Les arcs narratifs transformés.

- Les événements supprimés ou ajoutés.


Cette comparaison doit être accessible sans perdre le contexte du scénario.

---

# 10. ARTEFACTS À PRODUIRE

Le What-if doit produire des objets persistants, réutilisables et évolutifs.

Six types d'artefacts sont attendus.

## 10.1 Alternative Scenario

Artefact principal.

Contient :

- Titre.

- Roman d'origine.

- Description.

- Point de divergence.

- Hypothèses choisies.

- Branches.

- Résumé narratif.

- Chapitres.

- État de progression.

- Date de création et de modification.


## 10.2 Branching Tree

Arbre interactif des possibilités.

Contient les nœuds, les relations, les choix et les branches alternatives.

## 10.3 Character Fate Map

Carte des destinées.

Pour chaque personnage :

- Situation originale.

- Nouvelle situation.

- Évolution.

- Relations modifiées.

- Nouveaux objectifs.

- Destinée alternative.


## 10.4 Alternative Timeline

Chronologie alternative :

- Événements conservés.

- Événements supprimés.

- Événements modifiés.

- Nouveaux événements.

- Décalages temporels.


## 10.5 Narrative Documents

Documents fictifs issus du nouvel univers :

- Lettre.

- Journal intime.

- Article de presse.

- Témoignage.

- Rapport historique.

- Correspondance entre personnages.


Ces productions sont optionnelles et doivent être cohérentes avec la branche.

## 10.6 Alternative Book

Livre dérivé pouvant contenir :

- Couverture.

- Titre.

- Résumé.

- Chapitres.

- Personnages.

- Chronologie.

- Arcs narratifs.

- Fin alternative.


La génération d'un livre complet est une fonctionnalité avancée. Elle ne doit pas bloquer le MVP.

Tous les artefacts doivent être sauvegardables et associés au scénario concerné.

---

# 11. MODÈLE DE DONNÉES ET PERSISTANCE

Étudier et proposer les modèles Rails nécessaires.

Entités métier candidates :

|Modèle|Responsabilité|
|---|---|
|NarrativeEvent|Événement canonique|
|NarrativeEventRelation|Relations temporelles et causales|
|NarrativeArc|Arc narratif|
|NarrativeArcEvent|Association entre arcs et événements|
|CharacterState|État d'un personnage à un moment donné|
|NarrativeCondition|Conditions nécessaires ou alternatives|
|NarrativeBackbone|Version du backbone d'un roman|
|WhatIfScenario|Scénario alternatif|
|WhatIfDivergence|Intervention initiale ou ultérieure|
|WhatIfBranch|Branche alternative|
|WhatIfEvent|Événement d'une branche|
|WhatIfArtifact|Artefact généré|

Cette liste est une proposition conceptuelle, pas une obligation de créer systématiquement une table par objet.

L'agent doit étudier les modèles existants, leurs relations et les conventions du projet avant de figer le schéma.

### Principes de persistance

- Les données canoniques ne doivent jamais être modifiées par le What-if.

- Le Narrative Backbone doit être versionné.

- Les scénarios doivent conserver la version du Backbone utilisée.

- Les branches doivent pouvoir hériter des événements du canon sans les dupliquer intégralement.

- Les modifications doivent être stockées comme des interventions explicites.

- Les artefacts doivent être rattachés au scénario ou à la branche.

- Les générations doivent pouvoir être reprises sans retraiter inutilement les étapes déjà réalisées.


### Architecture de stockage

Privilégier PostgreSQL et les mécanismes déjà utilisés dans Roman 2.0.

Le Knowledge Graph et le Narrative Backbone doivent rester compatibles avec l'architecture existante.

Ne pas introduire Neo4j ou une nouvelle infrastructure sans justification architecturale précise.

Privilégier une représentation relationnelle adaptée, avec des relations et identifiants stables, ainsi que des structures JSONB lorsque cela présente un réel intérêt.

---

# 12. CONTRÔLE DE COHÉRENCE ET VALIDATION

Le système doit préserver une distinction stricte entre trois niveaux.

**CANON**

Faits établis dans le roman original et documentés par les sources.

**INFERENCES**

Interprétations causales ou narratives déduites par le modèle, accompagnées de leur justification et de leur confiance.

**ALTERNATIVE**

Éléments nouveaux introduits par le lecteur ou générés dans une branche.

Ces trois niveaux ne doivent jamais être confondus.

Le moteur doit également contrôler :

- La cohérence temporelle.

- Les connaissances disponibles pour chaque personnage.

- La cohérence des relations.

- Les conditions de réalisation des événements.

- La compatibilité avec les événements conservés.

- La cohérence des arcs narratifs.

- L'absence de contradiction non résolue.


Le système doit accepter qu'un scénario s'éloigne progressivement du canon.

Il ne faut pas imposer une fidélité absolue à l'histoire originale après le point de divergence.

En revanche, chaque nouvelle divergence doit être explicite et traçable.

---

# 13. VALIDATION DU NARRATIVE BACKBONE

Ne pas considérer qu'un graphe généré automatiquement est nécessairement correct.

Créer une stratégie de validation humaine et automatisée.

Pour une sélection d'événements majeurs, vérifier que le système sait répondre :

1. Quels événements ont contribué à provoquer cet événement ?

2. Quelles conditions étaient nécessaires ?

3. Quels événements ultérieurs en dépendent ?

4. Quels arcs narratifs sont concernés ?

5. Quelles motivations expliquent les décisions ?

6. Quelles évolutions alternatives étaient possibles ?


Critères d'évaluation :

- Fidélité au roman.

- Pertinence des causalités.

- Couverture des événements majeurs.

- Qualité de reconstruction des arcs.

- Cohérence temporelle.

- Exactitude des références aux chunks.

- Identification correcte des dépendances.

- Taux de relations causales erronées.

- Capacité à identifier les événements réellement bifurcatifs.


Accorder une attention particulière aux faux positifs causaux.

Une causalité inventée peut entraîner une simulation What-if profondément incohérente.

Chaque relation importante doit pouvoir être vérifiée dans les sources.

---

# 14. STRATÉGIE DE DÉVELOPPEMENT ET PÉRIMÈTRE MVP

Ne pas développer immédiatement toutes les fonctionnalités du produit final.

Procéder par étapes, en livrant un résultat testable à chaque étape.

## Phase 0 — Audit préalable

Avant tout développement :

- Examiner les modèles Rails existants.

- Examiner le schéma PostgreSQL.

- Examiner le KG existant.

- Identifier les tables de chunks et résumés.

- Identifier les mécanismes d'accès aux sources.

- Identifier les services d'enrichissement existants.

- Identifier les conventions de traitement LLM.

- Vérifier les possibilités de réutilisation des données.


Livrable : rapport d'audit et proposition d'architecture.

Aucune migration ne doit être engagée avant validation de cette architecture.

## Phase 1 — Narrative Event Registry

Construire l'inventaire des événements majeurs.

Objectif : obtenir une chronologie structurée et documentée.

Livrables :

- Extraction des événements macro.

- Consolidation méso.

- Références micro.

- Déduplication.

- Identification des événements structurants.

- Validation de l'inventaire.


## Phase 2 — Causal Graph

Construire les relations causales.

Livrables :

- Extraction des relations.

- Typologie des causalités.

- Gestion AND / OR.

- Justifications.

- Références sources.

- Scores de confiance.

- Validation des relations.


## Phase 3 — Narrative Arc Graph

Reconstruire les arcs narratifs.

Livrables :

- Identification des arcs.

- États initiaux et finaux.

- Objectifs et conflits.

- Événements charnières.

- Relations entre événements et arcs.

- Identification des transformations des personnages.


## Phase 4 — Narrative Backbone Consolidation

Assembler les quatre représentations.

Livrables :

- Backbone complet.

- Versionnement.

- Validation.

- Analyse des dépendances.

- Branching Potential.

- Interface interne d'inspection.


## Phase 5 — What-if MVP

Développer une première expérience fonctionnelle.

Périmètre :

- Sélection d'un événement majeur.

- Création d'une divergence.

- Identification des conséquences.

- Proposition de trois hypothèses alternatives.

- Choix d'une branche.

- Génération d'un premier récit alternatif.

- Sauvegarde du scénario.


## Phase 6 — What-if avancé

Ajouter progressivement :

- Divergences en cascade.

- Arbre de branches.

- Comparaison Canon / Alternative.

- Character Fate Map.

- Alternative Timeline.

- Génération de plusieurs chapitres.

- Artefacts documentaires.

- Livre dérivé.


---

# 15. ROMAN PILOTE ET STRATÉGIE DE TEST

Utiliser en priorité un roman déjà présent dans le corpus enrichi.

Premier candidat recommandé : Le Tour du monde en quatre-vingts jours de Jules Verne.

Raisons :

- Chronologie relativement lisible.

- Déplacements géographiques structurants.

- Événements et conséquences faciles à identifier.

- Contraintes temporelles intéressantes.

- Points de divergence intuitifs.


Premier scénario de test :

« Et si Phileas Fogg avait manqué son train ? »

Vérifier la capacité du système à identifier les conséquences sur :

- Les étapes suivantes.

- Les transports.

- Les rencontres.

- La chronologie.

- Le pari.

- La résolution de l'intrigue.


Deuxième candidat : Le Comte de Monte-Cristo.

Il permettra de tester :

- Les causalités multiples.

- Les motivations.

- Les secrets.

- Les intrigues parallèles.

- Les transformations des personnages.

- Les arcs narratifs complexes.


Ne pas relancer l'ingestion des romans si les données nécessaires existent déjà.

---

# 16. EXIGENCES TECHNIQUES ET MÉTHODOLOGIQUES

Respecter impérativement les principes suivants.

1. Réutiliser les données et traitements déjà disponibles.

2. Ne pas modifier le pipeline RAG existant sans nécessité démontrée.

3. Ne pas dupliquer les informations déjà présentes dans le KG.

4. Ne pas modifier les données canoniques à partir d'un scénario alternatif.

5. Préserver la traçabilité entre les événements et les chunks sources.

6. Distinguer les faits, les inférences et les inventions.

7. Conserver les niveaux de confiance.

8. Rendre les traitements reproductibles et versionnés.

9. Éviter les appels LLM inutiles et les retraitements coûteux.

10. Prévoir des traitements incrémentaux et idempotents.

11. Gérer les erreurs d'extraction sans invalider tout le traitement.

12. Prévoir des tests unitaires, d'intégration et de cohérence narrative.

13. Respecter les conventions Rails et les modèles existants.

14. Éviter toute complexité technologique non justifiée.

15. Garder une architecture compréhensible et maintenable par une équipe de développeurs juniors.


Le LLM doit être utilisé pour les tâches d'interprétation narrative, d'extraction et de génération.

La persistance, les contrôles de cohérence, les règles de dépendance et les mécanismes de versionnement doivent être implémentés de manière explicite et testable.

---

# 17. LIVRABLES ATTENDUS DE L'AGENT

Le travail doit produire les livrables suivants.

### Architecture et conception

- Rapport d'audit de l'existant.

- Architecture fonctionnelle du Narrative Backbone.

- Modèle conceptuel des données.

- Proposition de schéma PostgreSQL.

- Stratégie d'enrichissement.

- Contrats des services et des traitements.

- Architecture du moteur What-if.


### Données et enrichissement

- Event Registry.

- Causal Dependency Graph.

- Narrative Arc Registry.

- Character & World State Model.

- Narrative Backbone consolidé.

- Indicateurs de bifurcation.


### Application

- Modèles Rails.

- Migrations validées.

- Services d'extraction et de consolidation.

- Services de simulation contrefactuelle.

- API nécessaires.

- Interface What-if.

- Persistance des scénarios et branches.

- Gestion des artefacts.


### Qualité

- Tests unitaires.

- Tests d'intégration.

- Benchmark narratif.

- Rapport de validation sur le roman pilote.

- Identification des limites et dettes techniques.


---

# 18. MODE DE TRAVAIL ATTENDU

Le développement doit être conduit de manière méthodique.

**Ne pas coder immédiatement.**

Commencer par :

1. Auditer le dépôt et les données existantes.

2. Produire une proposition d'architecture.

3. Identifier les éventuelles ambiguïtés du modèle narratif.

4. Définir un schéma conceptuel précis.

5. Construire un prototype de Narrative Backbone sur une séquence réelle du roman pilote.

6. Faire valider la représentation avant de généraliser.

7. Proposer les migrations et le découpage des services.

8. Développer progressivement les phases validées.


Après chaque phase, fournir un rapport comprenant :

- Objectif de la phase.

- Travaux réalisés.

- Fichiers créés ou modifiés.

- Modifications de schéma.

- Tests exécutés et résultats.

- Données générées.

- Exemples réels issus du roman pilote.

- Limites identifiées.

- Décisions architecturales prises.

- Prochaine étape recommandée.


Ne pas considérer une phase comme terminée sur la seule base de tests techniques réussis.

Les données produites doivent être examinées sur des exemples réels du roman.

Toute décision architecturale structurante doit être documentée avant sa mise en œuvre.

---

# 19. CRITÈRES DE SUCCÈS

Le chantier sera considéré comme réussi lorsque Roman 2.0 sera capable de :

**Concernant le Narrative Backbone :**

- Reconstruire les principaux événements du roman.

- Reconstituer leurs relations temporelles et causales.

- Identifier les conditions nécessaires à leur réalisation.

- Reconstruire les arcs narratifs majeurs.

- Suivre les transformations des personnages.

- Identifier les événements présentant un potentiel de bifurcation.

- Justifier ses analyses par des passages du roman.


**Concernant le What-if :**

- Proposer des points de divergence pertinents.

- Permettre au lecteur d'introduire une modification.

- Identifier les conséquences directes et indirectes.

- Réévaluer les dépendances.

- Proposer plusieurs trajectoires alternatives.

- Permettre la création de divergences successives.

- Préserver la distinction entre canon et univers alternatif.

- Générer une nouvelle narration cohérente.

- Sauvegarder et reprendre les scénarios.

- Produire des artefacts persistants.


---

# 20. INSTRUCTION FINALE À L'AGENT

Ce chantier ne doit pas être abordé comme le développement d'un simple chatbot créatif.

Il s'agit de développer une véritable capacité d'intelligence narrative pour Roman 2.0.

La valeur ajoutée du produit repose sur sa capacité à comprendre la structure profonde d'un roman et à exploiter cette compréhension pour explorer des histoires alternatives.

Le Narrative Backbone constitue donc une brique stratégique et indépendante.

Il doit être suffisamment robuste pour servir au What-if, mais également aux futures fonctionnalités d'analyse et d'exploration narrative.

Le moteur What-if ne doit pas se contenter de produire du texte plausible : il doit pouvoir expliquer les conséquences d'une divergence à partir de la structure narrative du roman.

**Notre ambition : permettre au lecteur de découvrir non seulement ce qui s'est passé dans le roman, mais aussi ce qui aurait pu se passer, pourquoi et avec quelles conséquences sur l'ensemble de l'univers narratif.**

### PREMIÈRE MISSION

Commence exclusivement par la Phase 0 : audit de l'existant et proposition d'architecture.

Je souhaite recevoir :

1. Un état des lieux précis des données actuellement disponibles.

2. Une cartographie des modèles, tables et relations existants.

3. Une analyse de la manière dont les chunks micro, méso et macro peuvent alimenter le Narrative Backbone.

4. Une proposition de modèle conceptuel des quatre graphes.

5. Un exemple concret de reconstruction narrative sur une séquence du roman pilote.

6. Une proposition de schéma PostgreSQL et de modèles Rails.

7. Une estimation des traitements LLM et de leur coût potentiel.

8. Un découpage technique réaliste des phases de développement.


**Ne lance aucune migration, ne modifie aucun modèle existant et ne déclenche aucun nouvel enrichissement massif avant validation de cette première proposition.**

L'objectif de cette première étape est de valider ensemble la bonne représentation de la structure narrative avant d'engager le développement.

---

**Vision cible : Roman 2.0 ne doit plus seulement connaître les personnages, les lieux et les événements d'un roman. Il doit comprendre comment et pourquoi son histoire tient debout, afin de permettre au lecteur d'en explorer toutes les réalités alternatives possibles.**

## **Mes trois recommandations avant de transmettre le brief**

1. **Ne pas laisser l'agent réduire le Narrative Backbone à un simple graphe d'événements.** Les quatre dimensions (événements, causalités, arcs et états) sont complémentaires et doivent être présentes dans sa proposition d'architecture.

2. **Exiger un prototype réel avant les migrations.** Une séquence du Tour du monde en quatre-vingts jours doit permettre de vérifier que le modèle représente correctement une histoire avant de généraliser.

3. **Faire attention à la distinction entre causalité et hypothèse.** C'est probablement le point le plus difficile techniquement. Une causalité inférée par le LLM ne doit jamais être enregistrée comme un fait canonique sans justification et qualification.

Je commencerais par faire produire à l'agent son rapport de Phase 0, puis je te recommande de me soumettre ce rapport pour une revue architecturale avant de lui donner le feu vert pour coder.
