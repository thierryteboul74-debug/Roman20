# Narrative Backbone, WI-1b : registre des événements

*Branche `feature/narrative-backbone-wi1b` · 8 décembre 2026 · **rapport de phase ; relecture humaine du pilote :
événements sans citation et événements corrigés validés le 8 décembre***

Suite de [NARRATIVE_BACKBONE_PHASE0.md](NARRATIVE_BACKBONE_PHASE0.md) (§ 3, § 4.1, § 5.1 et § 8). La migration
des trois tables a été validée avant d'être écrite.

---

## 1. Objectif et périmètre

**Objectif.** Faire l'inventaire des événements du roman. Pour chacun : son ordre dans le récit et dans
l'histoire, ses participants, rattachés au Knowledge Graph, et sa preuve dans le texte.

**Hors périmètre.**
- Aucun lien de cause : c'est le graphe causal (WI-2).
- Aucun arc, aucun état de personnage : WI-3.
- Aucun affichage pour les lecteurs.

**Couche facultative.** Par défaut, le backbone ne contient que les fiches personnages
(`narrative.layers: [profiles]`). Le registre se construit à la demande :

```bash
bin/rails roman:narrative BOOK_ID=2 LAYERS=profiles,events
```

Les autres livres ne sont donc ni reconstruits ni facturés.

## 2. Ce qui a été fait

### 2.1 Construction du registre

La construction tient en quatre passes. Elle ne relance pas l'ingestion et lit les données existantes.

| Passe | Entrée | Sortie | Appels (pilote) |
|---|---|---|---|
| Macro | synopsis et résumés de chapitres, par lots de 25 000 caractères | événements structurants, environ 1,2 par chapitre | 2 |
| Épisodes | un chapitre : son résumé et les résumés de ses épisodes | 2 à 5 événements par épisode, qui reprennent les clés des événements structurants | 37 |
| Consolidation | candidats des deux passes | fusion des doublons et ordre provisoire du récit | 0 (Ruby) |
| Preuves | le texte du chapitre (micro-chunks numérotés) | verdict et citation exacte par événement, avec correction si le texte dément le résumé | 37 à 48 |

**Règles d'enregistrement.** Elles sont écrites en Ruby, versionnées (`RULES_VERSION`) et incluses dans
l'empreinte du backbone.
- **Une citation est retrouvée dans le texte par Ruby, jamais crue sur parole.** Ruby recherche d'abord le
  texte exact, puis tolère des espaces et des apostrophes différentes, puis des fragments. Une citation
  introuvable n'est pas une preuve. Le modèle est relancé une fois pour les citations introuvables.
- **Statuts et confiance :**
  - `verified` (90) : au moins une citation confirme l'événement ;
  - corrigé (75) : le texte dément le résumé, et c'est la version du texte qui est enregistrée ;
  - `proposed` (40) : aucune citation ;
  - `rejected` (10) : démenti par le texte, sans correction possible.
- **Ce qui compte comme fait du roman (CANON).** Seuls les statuts `verified` et `human_validated` y comptent
  (scope `NarrativeEvent.canon`). Un résumé n'est jamais une preuve.
- **Une citation, un événement.** Deux événements prouvés par le même passage sont fusionnés. Un événement
  sans preuve qui en double un autre est fondu dans l'événement prouvé, si trois conditions sont réunies :
  chapitre identique ou voisin, même type, un agent commun.
- **Analepse.** Un événement n'est retenu comme analepse que si deux conditions sont réunies :
  - le modèle la signale ;
  - le texte l'annonce explicitement (« On se rappelle… », « La veille… »).

  Sinon, l'ordre de l'histoire suit l'ordre du récit.
- **Clés stables et lisibles,** par exemple `ch12-fogg-propose-sauver-jeune-femme-destinee`.
- **Participants.** Ils sont rattachés aux entités du graphe par correspondance exacte de leurs alias, sans
  jamais rapprocher un nom commun. Un lieu est cherché d'abord parmi les lieux du graphe, puis parmi les
  organisations (le Reform-Club est une organisation dans le graphe). Un nom introuvable est noté dans les
  sources de l'événement.

### 2.2 Autour du registre
- **Page d'inspection interne `/books/:id/backbone`,** réservée aux administrateurs :
  - accès depuis la fiche du livre, « Mon univers » et l'étape « Knowledge Graph » du pipeline ;
  - ordre du récit ou chronologie de l'histoire ;
  - filtres : sans citation, corrigés, rejetés, analepses, noms non résolus ;
  - pour chaque événement : participants et citation ouverte dans le tiroir des sources, avec le passage
    surligné ;
  - styles des écrans du pipeline : aucun nouveau style.

  Les lecteurs n'y ont pas accès.
- **Transferts : le format d'export passe en version 3.**
  - Il embarque les événements, leurs participants et leurs preuves.
  - Les identifiants sont renumérotés à l'import, y compris les résumés cités dans `sources`.
  - Une mise à jour peut ajouter un registre à un livre déjà importé.
  - Les formats 1 et 2 restent lisibles. Une base au code antérieur refuse un fichier au format 3 :
    **déployer avant d'importer**.
- **Purge, volume de la base, gardes PostgreSQL :** les trois tables sont prises en compte. Les
  avertissements avant suppression d'un livre comptent les événements.
- **Banc d'essai `bin/rails roman:narrative_check BOOK_ID=…`** (gratuit). Il compare le registre au jeu de
  référence relu à la main, `config/narrative_benchmarks/le-tour-du-monde-en-quatre-vingts-jours.yml`
  (§ 5.1 et § 1.3). Les événements sont retrouvés par chapitre et par motifs, jamais par identifiant local.

## 3. Schéma de la base

Migration `20261208140000_create_narrative_events`, validée le 8 décembre :

| Table | Contenu | Contraintes principales |
|---|---|---|
| `narrative_events` | clé stable, titre, description, type, chapitre, épisode (chunk macro), ordre du récit, ordre de l'histoire, repère temporel, importance, confiance, statut, `sources` | uniques par backbone : clé, ordre du récit, ordre de l'histoire ; CHECK des énumérations et des longueurs ; FK composites (corpus, chapitre) et (corpus, chunk macro) |
| `narrative_participants` | événement, entité du graphe du backbone, rôle (agent, patient, witness, location, object) | unique (événement, entité, rôle) ; FK composites vers le même backbone et le même graphe |
| `narrative_evidences` | événement, micro-chunk, citation, positions, verdict, appel IA | longueur de la citation égale à l'écart des positions ; unique (événement, chunk, position) |

Autres modifications :
- un index unique `narrative_backbones (id, corpus_version_id)`, cible des clés composites ;
- six triggers : une garde de gel avec le backbone et une interdiction de TRUNCATE sur chacune des trois
  tables. Le nombre de triggers d'immutabilité passe de 38 à 44.

Aucune table existante n'est modifiée. Les trois écarts validés par rapport au § 6.1 sont :
- des clés étrangères explicites au lieu de liens polymorphes ;
- des preuves uniquement textuelles ;
- `narrative_arc_id` reporté à WI-3.

## 4. Tests

| Suite | Tests | Résultat |
|---|---|---|
| `test/services/roman/narrative_events_test.rb` | 18 : passes, corrections, doublons, sans citation, analepses avec et sans marqueur, rejet, reprise après interruption, gel, clés étrangères, purge, consolidation, recherche des citations, participants, clés stables | OK |
| `test/services/roman/narrative_benchmark_test.rb` | 4 : recherche par motifs, contrôles, cohérence du jeu du pilote | OK |
| `test/integration/backbones_test.rb` | 6 : ordres, filtres, tiroir des sources, accès réservé, liens | OK |
| `test/services/roman/transfer_test.rb` | 17, dont 3 nouveaux : aller-retour au format 3, mise à jour d'un livre importé sans registre, format 2 toujours lisible | OK |
| Suite complète | 472 | 19 échecs et 3 erreurs, **tous préexistants** |

Les 19 échecs et 3 erreurs sont identiques sur `master` (c4ba74a), vérifiés dans une copie de travail
séparée :
- textes d'interface renommés (« Discussion », « Et si...? », « Qui vous répond ? », Explorer) ;
- « Description publique vide » : le faux client IA des tests ne connaît pas le schéma du générateur de
  description de la PR #84.

Aucun appel IA réel pendant les tests. Brakeman : aucun nouvel avertissement. Rubocop : les nouveaux
fichiers sont corrigés automatiquement ; il reste des métriques de longueur de méthode, comme dans le reste
du dépôt.

## 5. Résultats sur le roman pilote

**Backbone v8 (actif).**

| Mesure | Valeur |
|---|---|
| Événements | 222 sur 37 chapitres |
| Vérifiés par une citation exacte | 203, dont 3 corrigés par le texte |
| Sans citation | 19, dont 7 au chapitre XIII et 4 au chapitre XXXII |
| Rejetés | 0 |
| Analepses | 0 |
| Noms non rattachés au graphe | 23 (33 avant le repli des lieux sur les organisations) |

**Coût.** Les constructions payées ont coûté environ 0,09, 0,19 et 0,10 $. Les reconstructions suivantes
(règles Ruby changées) ont été rejouées par le cache à 0 $. Budget dépensé : 12,34 $ sur 35.

### 5.1 Les 16 événements de référence (§ 5.1)

Résultat : **16 retrouvés sur 16.**
- 13 sont confirmés par une citation.
- E9 est retrouvé sans citation.
- E4 et E10 ne figurent que dans la description d'un autre événement :

| Réf. | Événement de référence | Dans le registre |
|---|---|---|
| E1 | Le Mongolia arrive à Bombay avec deux jours d'avance | « Le Mongolia atteint Bombay deux jours en avance » : vérifié |
| E2 | Passepartout entre chaussé dans la pagode | « Passepartout entre dans la pagode sans enlever ses chaussures » : vérifié |
| E3 | Train Bombay → Calcutta | « Le train part avec Fogg et Passepartout à bord » : vérifié |
| E4 | Fix renonce et reste à Bombay | seulement dans la description de E3 (« … tandis que Fix change d'avis et reste à Bombay ») |
| E5 | Voie interrompue à Kholby | « Le train s'arrête à Kholby en raison d'une interruption » : vérifié, mais la citation (la hutte, l'enclos) est voisine du fait, pas le fait |
| E6 | Achat de l'éléphant | « Fogg achète un éléphant pour deux mille livres » : vérifié |
| E7 | Cortège du sutty | « Ils entendent une procession de brahmanes proche » : vérifié |
| E8 | Fogg décide de sauver la femme | « Fogg propose de sauver la jeune femme destinée au sacrifice » : vérifié par « Si nous sauvions cette femme ? dit-il. » |
| E9 | Passepartout enlève Aouda | « Passepartout réussit à sauver Aouda » : bon agent, mais **sans citation** dans cette construction |
| E10 | Fogg emmène Aouda jusqu'à Hong-Kong | « Fogg assure la sécurité de Mrs. Aouda » : la description le dit, pas le titre |
| E11 | Arrivée à Calcutta | « Fogg, Aouda et Passepartout descendent du train à Calcutta » : vérifié |
| E12 | Procès pour sacrilège | « Fogg et Passepartout sont accusés de sacrilège » : vérifié |
| E13 | Embarquement sur le Rangoon | « Fogg assure le confort de Mrs. Aouda à bord du Rangoon » (ch. XVI) : vérifié |
| E20 | Le révérend Wilson est prévenu | « Passepartout confirme le mariage pour le lendemain » : vérifié |
| E21 | Passepartout découvre qu'on est samedi | « Fogg découvre que le mariage est prévu un jour trop tard » : **mauvais acteur**, pas d'analepse |
| E22 | Fogg entre au Reform-Club et gagne | « Phileas Fogg apparaît au Reform-Club » : vérifié |

### 5.2 Erreurs des résumés relevées au § 1.3, et analepse

Résultat : **2 contrôles réussis sur 5.**

| Contrôle | Résultat |
|---|---|
| Erreur 1 : « Fix suit Fogg dans le train » | **Échec.** « Fix décide de suivre Fogg jusqu'à Calcutta » est vérifié par une citation qui montre son **intention** (« Son parti fut aussitôt pris de l'accompagner »), pas l'issue (il y renonce quelques lignes plus loin). Le registre se contredit : la description de E3 dit l'inverse. |
| Erreur 2 : c'est Passepartout qui enlève Aouda | **Réussi** : Passepartout est l'agent. Dans cette construction, l'événement n'a pas de citation. Il était corrigé et vérifié dans deux constructions précédentes. |
| E21 : c'est Passepartout qui découvre l'erreur de date | **Échec** (voir E21). |
| Analepse, ordre de l'histoire : E21 avant E22 | **Échec** : l'analepse « On se rappelle qu'à huit heures cinq… » n'est pas signalée par le modèle. |
| Analepse, ordre du récit : E22 raconté avant E21 | Réussi. |

**Autres exemples réels.**
- **Correction par le texte.** Le résumé disait « Fogg et son groupe avancent à travers la forêt indienne ».
  Le registre enregistre « … à travers la plaine après avoir quitté la pagode », sur la citation « Une heure
  après avoir quitté la pagode de Pillaji, il se lançait à travers une immense plaine. »
- **Doublon fondu.** « Fogg et Passepartout arrivent à Suez » (ch. VI, sans citation) est fondu dans « Fogg et
  Passepartout arrivent au bureau du consul » (ch. VII, vérifié).

## 6. Limites et dette technique

- **Vérification par `gpt-4o-mini`.** C'est la limite principale.
  - Il accepte une intention comme preuve de l'issue (erreur 1).
  - Il cite parfois un passage voisin du fait (E5).
  - Il ne signale pas l'analepse de E21.
  - Les résultats varient d'une construction à l'autre : selon la construction, ce sont les chapitres XI ou
    XIII qui restent sans citation.
- **Analepses.** La règle est stricte : aucun faux positif sur le pilote, mais la seule analepse de
  référence est manquée. Les constructions précédentes en avaient inventé 13, puis 2, avant le contrôle
  du marqueur dans le texte.
- **19 événements sans citation.** Ils ne sont jamais présentés comme faits du roman, mais restent
  visibles dans la page d'inspection.
- **23 noms non rattachés au graphe.** Il s'agit de noms communs (« train », « passager ») et de lieux absents
  du graphe (Singapour). C'est voulu : un nom non rattaché vaut mieux qu'un mauvais personnage.
- **Banc d'essai.** Il repose sur des motifs, et un seul roman est annoté. C'est une aide à la relecture, pas
  un juge : l'évaluation humaine reste obligatoire.
- **Validation humaine.** Le statut `human_validated` existe dans le schéma, mais rien ne permet encore de
  valider ou corriger un événement depuis la page d'inspection.
- **Format 3.** Il est refusé par une base dont le code est antérieur à WI-1b.

## 7. Décisions d'architecture

1. **Couche facultative et empreinte complète.** Les couches demandées, les prompts, les réglages et
   `RULES_VERSION` font partie de l'empreinte du backbone. Toute modification crée une nouvelle version ; les
   appels déjà payés sont rejoués par le cache.
2. **Le texte seul prouve.** Les résumés proposent, le texte confirme. La position d'un événement dans le
   récit vient de sa citation.
3. **L'ordre de l'histoire n'est modifié que par une analepse attestée par le texte.** Ce n'est jamais une
   déduction du modèle.
4. **Le banc d'essai ne dépend d'aucun identifiant local.** Il vaut d'une base et d'une version à l'autre.

## 8. Décisions demandées

1. **Relire le registre du pilote** sur `/books/2/backbone`. Relu le 8 décembre : les événements sans
   citation et les événements corrigés sont validés. Reste avant WI-2 : les contrôles en échec du § 5.2.
2. **Un modèle plus fort pour la seule passe de preuves ?**
   - **Problème.** Les échecs ci-dessus viennent tous de la vérification.
   - **Volume mesuré sur le pilote.** Environ 200 000 tokens en entrée et 20 000 en sortie par construction,
     en 48 appels.
   - **Coût.** Environ 0,2 × prix d'entrée + 0,02 × prix de sortie (prix en $ par million de tokens) :
     - avec `gpt-4o-mini` : 0,04 $ ;
     - avec un modèle de la gamme `gpt-4o` ou `gpt-4.1` : de l'ordre de 0,5 à 0,7 $. Ces prix sont **à
       vérifier** sur la page de tarifs d'OpenAI, puis à ajouter à `pricing` dans `config/roman_ai.yml`.
   - **Proposition.** Un essai unique sur le pilote, jugé avec `roman:narrative_check` et une relecture.
3. **Ensuite : WI-2 (graphe causal).** Il partira de ce registre et du jeu annoté du § 5.2.

## 9. Pour reprendre localement

- **Redémarrer le serveur** (`bin/rails restart`) : `config/roman_ai.yml` a changé.
- **Migrer la base :** `bin/rails db:migrate`.
- **Construire le registre :** `bin/rails roman:narrative BOOK_ID=… LAYERS=profiles,events`.
- **Contrôler le registre du pilote :** `bin/rails roman:narrative_check BOOK_ID=…`.
