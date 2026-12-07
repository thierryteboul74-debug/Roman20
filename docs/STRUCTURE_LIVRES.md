# Découpage structurel des livres : diagnostic et processus robuste

*Branche `feature/pipeline-structure-quality` · décembre 2026*

## 1. Diagnostic

Les logs du pipeline (étape « 3. Structure ») montrent des livres dont le découpage en chapitres est faux :
des dizaines de « chapitres » d'une seule page et de quelques caractères. Un audit automatique
(`bin/rails roman:structure_audit`) a été lancé sur les 16 livres en base.

| Livre | Score | Sections vides | Anomalies |
|---|---|---|---|
| Prime Time | 0/100 | 88 / 91 | sommaire pris pour des chapitres ; « Prologue » = 95 % du texte |
| The Two Towers | 37/100 | 42 / 63 | sommaire pris pour des chapitres ; numérotation en double |
| The Power of Play | 38/100 | 25 / 58 | sommaire pris pour des chapitres ; « Notes » vides |
| Wool | 43/100 | 82 / 166 | sommaire pris pour des chapitres ; numérotation en double |
| The Return of the King | 45/100 | 19 / 45 | sommaire pris pour des chapitres ; « BOOK SIX » non reconnu |
| Nexus | 45/100 | 15 / 41 | sommaire pris pour des chapitres |
| Le Da Vinci code | 73/100 | 4 / 19 | entrées du sommaire avec numéros de page restées |
| Fondation, Fellowship, Sapiens… | ≥ 85/100 | ≤ 5 | parties typées comme chapitres (« DEUXIEME PARTIE ») |
| Tour du monde, Alice, Petit Prince, Arcanes du chaos | 100/100 | 0 | — |

### Causes, par ordre d'impact

1. **Le sommaire n'est pas reconnu** (6 livres). `StructureParser#detect_table_of_contents_headings`
   n'écarte un sommaire que si le corps du livre recommence avec **exactement le même format** de titre.
   Or le format change souvent entre le sommaire et le corps :
   - Wool : « Chapter 1 » dans le sommaire, « 1 » dans le corps ;
   - Two Towers : « CHAPTER 1: THE DEPARTURE OF BOROMIR » puis « Chapter 1 » ;
   - Nexus : « CHAPTER 1: What Is Information? » sur une ligne, puis sur deux lignes dans le corps.

   Chaque entrée devient un chapitre de 10 à 40 caractères. La dernière entrée absorbe les pages
   liminaires (Wool, « Chapter 82 », pages 5–10).
2. **Les titres du corps sont absents du texte extrait** (Prime Time). Il n'y a aucun « Chapitre N »
   dans les 817 000 caractères du corps. Les seuls nombres isolés sont des appels de note. Aucune
   heuristique textuelle ne peut retrouver ces chapitres.
3. **Parties non reconnues** : « Part 1 – Holston », « BOOK FOUR », « BOOK SIX » (la règle n'accepte que
   « PARTIE N »), ou parties reconnues comme chapitres (Fondation). La numérotation semble alors repartir à 1.
4. **Pièces annexes vides** : des « Notes » de 6 caractères listées comme chapitres (Power of Play).

### Conséquences

- Navigation par chapitres et mode marque-page faussés.
- Un **résumé de chapitre payant par section vide** (82 pour Wool, 88 pour Prime Time), sans valeur.
- Des résumés et un Knowledge Graph appuyés sur des « chapitres » qui ne correspondent à rien dans le livre.

## 2. Ce qui est livré sur cette branche : l'évaluation de qualité

`lib/roman_pipeline/structure_audit.rb` évalue un découpage sans appel IA et sans relire le PDF.
Il produit un score de 0 à 100 explicable, trois niveaux (fiable, à vérifier, défaillant) et la liste
des sections suspectes.

| Anomalie | Règle | Pénalité |
|---|---|---|
| `toc_as_chapters` | ≥ 3 sections consécutives de moins de 250 caractères | 25 + 35 × part des sections touchées (max. 60) |
| `dominant_section` | une section contient ≥ 45 % du texte (livre de plus de 60 000 caractères) | 50 × part du texte |
| `numbering_restart` | la numérotation repart en arrière sans changement de partie (suites arabe et romaine distinctes) | 15 |
| `part_as_chapter` | titre de partie (« DEUXIEME PARTIE », « BOOK FOUR ») typé comme un chapitre | 10 + 1 par titre (max. 15) |
| `stub_section` | section quasi vide isolée | 3 par section (max. 15) |

Seuils : 80 et plus pour « fiable », 55 et plus pour « à vérifier », moins de 55 pour « défaillant ».
Ils ont été calibrés sur les 16 livres en base : aucun faux positif parmi les livres bien découpés.

L'audit apparaît à quatre endroits :
- **Analyse du PDF, avant lancement** : un avertissement apparaît si le découpage est douteux, et les
  sections suspectes sont surlignées. C'est le meilleur moment, car aucun appel payant n'a encore eu lieu.
- **Page Pipeline** : badge « Structure à vérifier » ou « Structure défaillante » sur le livre ; le motif
  s'affiche au survol.
- **Étape 3. Structure** : score, anomalies, et lignes suspectes surlignées avec leur motif.
- **Console** : `bin/rails roman:structure_audit` liste tous les livres, du pire au meilleur ;
  `BOOK_ID=23` ajoute le détail des sections. `roman:estimate` affiche aussi l'audit.

Il n'y a aucune modification de schéma. L'audit est recalculé à la volée à partir des chapitres en base.

## 3. Processus proposé pour un découpage robuste

Principe : **ne plus dépendre d'un seul signal.** On combine trois sources de structure, de la plus fiable
à la moins fiable. On produit un découpage candidat par source, puis l'audit ci-dessus départage les candidats.

```
PDF ─┬─> (1) Sommaire intégré au PDF (signets) ──┐
     ├─> (2) Sommaire imprimé, utilisé comme guide ─┼─> découpages candidats ─> audit + concordance ─> meilleur découpage
     └─> (3) Heuristiques actuelles (StructureParser) ┘                                                │
                                                                                     garde-fous finaux ┘
```

### (1) Sommaire intégré au PDF (signets) : source principale quand il existe
- `pdf-reader` (déjà utilisé) donne accès aux signets : titre, page de destination et hiérarchie.
- Vérifié sur les 6 PDF encore stockés (5 livres) : tous ont des signets (Tour du monde : 38, Alice : 14,
  Fondation : 49 avec la hiérarchie Parties / Chapitres, De l'autre côté du miroir : 13).
- Points d'attention : décoder les titres en UTF-16 (observé), et chercher chaque titre dans le texte nettoyé
  de sa page de destination pour obtenir la frontière exacte. Les signets techniques (« Couverture »,
  « Page titre », « Copyright ») sont classés en pièces liminaires.
- **Seule solution pour Prime Time**, dont les titres de chapitre n'existent pas dans le texte extrait.

### (2) Sommaire imprimé, utilisé comme guide et non plus ignoré
- **Détection par densité** plutôt que par répétition exacte : une zone située dans les ~15 % premiers du
  livre, avec au moins 3 lignes-titres consécutives sans prose entre elles. Elle est détectée qu'elle ait
  un intitulé (« Contents », « TABLE DES MATIÈRES ») ou non.
- La zone devient une pièce liminaire (exclue du marque-page). Ses entrées ne sont **jamais** des chapitres.
- Chaque entrée est ensuite **recherchée dans le corps** par correspondance normalisée (casse, ponctuation,
  « Chapter 3 » = « 3 », titre sur une ou deux lignes, numéro de page final retiré, ordre imposé).
  Cela corrige Wool, Two Towers, Return of the King, Nexus et Power of Play.
- Le nombre d'entrées sert de **contrôle** : un découpage du corps qui trouve 82 chapitres quand le sommaire
  en annonce 82 est confirmé.

### (3) Heuristiques actuelles : solution de repli
Le `StructureParser` actuel reste le filet de sécurité. On l'étend pour :
- les parties anglaises et les variantes : « Part 1 – Holston », « BOOK FOUR », « LIVRE II », « TOME I » ;
- les titres collés au texte en début de page (« Prologue Aujourd'hui… » dans Prime Time).

### Arbitrage et garde-fous
- Chaque candidat est noté par `StructureAudit`, avec un bonus de concordance avec le sommaire (nombre et
  ordre des titres). Le candidat retenu est celui qui obtient le meilleur score.
- Garde-fou final : une section quasi vide placée juste avant une autre (un titre seul) est **fusionnée**
  avec la suivante au lieu de produire un chapitre et un résumé payant.
- Si le meilleur candidat reste « défaillant », l'écran d'analyse le signale avant tout lancement payant.
  C'est déjà livré.
- **Pas d'appel LLM** dans le découpage (règle d'économie du projet). Un appel unique sur la zone du sommaire
  pourrait servir de dernier recours, mais il n'est pas recommandé tant que (1) et (2) n'ont pas été mesurés.

## 4. Plan

| Étape | Contenu | Livres corrigés | Coût |
|---|---|---|---|
| A ✅ | Audit de qualité (cette branche) | — (diagnostic) | aucun |
| B ✅ | Sommaire imprimé détecté par densité et exclu | Wool, Two Towers, RotK, Nexus, Power of Play | aucun |
| C ✅ | Sommaire imprimé utilisé comme guide de recherche dans le corps, contrôle de concordance | idem, plus Da Vinci | aucun |
| D ✅ | Signets du PDF comme source principale, arbitrage entre candidats | Prime Time, plus sécurité générale | aucun |
| E ✅ | Parties étendues (Part, Book, Livre, Tome), titres collés, notes de fin, fusion des sections titre seul | Fondation, Fellowship, Sapiens | aucun |
| F | Retraitement des livres défaillants | les 6 livres « défaillants » | **payant** : à estimer livre par livre avec l'écran d'analyse |

À noter :
- Tests : chaque étape est couverte par des extraits réels (lignes de sommaire et titres uniquement) des livres
  en échec, ajoutés à `test/lib/structure_parser_test.rb`. Validation finale avec `roman:structure_audit`.
- `StructureParser::VERSION` change aux étapes B à E : les corpus existants apparaîtront « produits par un pipeline
  antérieur ». C'est le mécanisme de retraitement déjà en place, sans migration.
- Les PDF ne sont pas conservés : le retraitement (F) exige de redéposer chaque PDF.
- Aucune modification du schéma de base de données n'est nécessaire.

## 5. Réalisation des étapes B à E

### Ce qui a changé dans le découpage

Le découpage passe par `StructureParser.segment(texte, pages, outline:)`, appelé par `DocumentPipeline.build`.
L'import et l'écran d'analyse utilisent donc tous les deux le nouveau découpage.

1. **Signets** (`lib/roman_pipeline/pdf_outline.rb`, étape D). Le lecteur décode les titres UTF-16, résout
   les destinations (directes, actions GoTo, destinations nommées) et se protège des cycles. Toute erreur de
   lecture donne un sommaire vide. Les pièces liminaires (Cover, Contents, Title Page, Dedication…) rejoignent
   le préambule. Une entrée de premier niveau ayant des sous-entrées devient une partie, tout comme
   « BOOK I » au même niveau que ses chapitres. Chaque titre est situé à sa ligne exacte dans sa page.
2. **Sommaire imprimé** (étapes B et C). Une zone d'au moins 3 titres consécutifs sans phrase de récit entre
   eux est un sommaire, en tête comme en fin de livre. Ses entrées ne sont jamais des chapitres. La dernière
   entrée n'en fait partie que si elle prolonge la numérotation (Wool : 81 puis 82) : un titre en haut de page
   suivi de récit est le début du corps (Two Towers, Nexus). Les entrées sont ensuite recherchées dans le corps
   (« Chapter 3 » = « 3 », intitulé normalisé) ; un intitulé retrouvé en haut de page devient un titre. La
   recherche est annulée si moins de la moitié des entrées sont retrouvées, pour ne pas prendre d'appels de
   note pour des chapitres.
3. **Heuristiques renforcées** (étape E). Les parties « Part 1 – Holston », « BOOK FOUR », « LIVRE PREMIER »
   sont reconnues. Un intitulé en majuscules sous « Chapter N » complète le titre. Les titres collés au texte
   en haut de page (« Prologue Aujourd'hui… ») sont détectés. Les intertitres des notes de fin qui reprennent
   les chapitres restent dans « Notes ». Une section réduite à son titre est fusionnée avec sa voisine, mais
   un chapitre court contenant une phrase est conservé.
4. **Arbitrage.** Les deux découpages candidats, signets et texte, sont notés par `StructureAudit`. À score
   égal, les signets gagnent (+5), sauf s'ils sont deux fois moins fins que le texte (−15).

`StructureParser::VERSION` passe à `section-boundaries/6`. L'écran d'analyse et `roman:estimate` indiquent la
source du découpage retenue : signets du PDF ou titres du texte.

### Résultats sur les PDF réels (banc d'essai local, aucun appel IA)

| Livre | Avant (score, sections) | Après (score, sections, source) |
|---|---|---|
| Wool | 43, 166 dont 82 vides | 100, 87 dont 5 parties « Part N – … », signets |
| The Two Towers | 43, 42 avec 2 sommaires | 100, 25 avec BOOK THREE / FOUR, signets |
| The Return of the King | 51, 36 | 100, 29 avec BOOK FIVE / SIX et appendices, signets |
| Nexus | 76, 31 avec notes en double | 100, 17 avec PART I–III et une section NOTES, signets |
| Le Da Vinci code | 73, 20 | 100, 14, texte (pas de signets) ; sommaire retrouvé à 8/8 |
| Fellowship of the Ring | 85, 24 | 100, 25 avec BOOK I / II, signets |
| Tour du monde (pilote), Alice, Miroir, Petit Prince, Shift, Fondation | 97–100 | 97–100, titres complets des chapitres, signets |

En mode texte seul (PDF sans signets), tous les livres du banc obtiennent au moins 85/100.

### Limites
- **Prime Time et The Power of Play** : leurs PDF ne sont pas disponibles. Le banc d'essai a utilisé le texte en
  base, sans les sauts de page. Le sommaire de Prime Time est bien écarté, mais son corps ne contient aucun
  titre : seuls les signets, s'il y en a, ou un titre collé en haut de page pourront le découper. **À vérifier
  au redépôt du PDF** sur l'écran d'analyse.
- Un chapitre réellement très court (« XI Réveil… », De l'autre côté du miroir) reste signalé comme
  « section vide » par l'audit : c'est une alerte mineure, sans effet sur le découpage.
- Les livres déjà en base ne changent pas tant qu'ils ne sont pas retraités. Le changement de version les fait
  apparaître comme « produits par un pipeline antérieur » ; le retraitement (étape F) est payant et demande de
  redéposer le PDF.
- La source du découpage (signets ou texte) n'est pas enregistrée en base : pas de migration. Elle est visible
  à l'analyse et se recalcule à chaque traitement.
