# Import EPUB et texte brut — conception (non prioritaire)

Statut : **en attente**. Conception rédigée le 10 décembre 2026, rien d'implémenté. Branche : `feat/import-epub-txt`.

## Diagnostic

- **Aucune migration nécessaire** : `corpus_versions` enregistre `source_filename` et `source_sha256`, sans rien de propre au PDF.
- **Le PDF n'intervient qu'en amont du pipeline** :
  - `lib/roman_pipeline/pdf_extractor.rb` : produit une liste de pages `{ page:, text: }` ;
  - `lib/roman_pipeline/pdf_outline.rb` : sommaire (entrées `title / page / depth`) ;
  - `app/services/roman/catalog/pdf_identity.rb` : titre, auteur et langue provisoires ;
  - `app/services/roman/catalog/pdf_cover.rb` : couverture de repli (pièce jointe `pdf_cover`).
- **Filtres sur `.pdf`** : `Roman::PdfBookImport#pdf_file?`, `CorpusVersionsController#create`, champ `accept` de `books/new` et `corpus_versions/new`.
- **Tout l'aval travaille sur les pages et n'a pas à changer** : `DocumentPipeline`, `StructureParser.segment(text, pages, outline:)`, `Chunker`, chunks (`page_start` / `page_end`), RAG, résumés, KG.

## Architecture proposée

Un lecteur par format, qui produit **les mêmes `pages` et le même `outline` que le PDF**. Pas de pipeline parallèle.

| | EPUB | Texte brut (.txt) |
|---|---|---|
| Extraction | zip : `META-INF/container.xml` → OPF → fichiers XHTML dans l'ordre de lecture (spine), texte extrait par blocs (`p`, `h1-h6`…) avec Nokogiri | Détection de l'encodage (UTF-8, sinon Windows-1252), fins de ligne normalisées, en-tête et pied de page Gutenberg retirés |
| Pages | Pages virtuelles d'environ 1 800 caractères, coupées entre deux paragraphes | Idem |
| Structure | Sommaire de l'EPUB (`nav.xhtml` ou `toc.ncx`) converti en entrées `title / page / depth` | Heuristiques existantes de `StructureParser` |
| Identité | Métadonnées OPF : `dc:title`, `dc:creator`, `dc:language` | En-tête Gutenberg (`Title:` / `Author:`), sinon premières lignes et nom du fichier |
| Couverture de repli | Image de couverture déclarée dans l'EPUB | Aucune (Open Library seul) |

- Aiguillage `RomanPipeline::SourceDocument.for(path)` (PDF, EPUB ou TXT, selon l'extension et la signature du fichier) ; le code passe de `pdf_path` à `source_path`.
- Nettoyage allégé pour EPUB et TXT (normalisation seule : ni en-têtes courants, ni numéros de page, ni césures) ; chaque format a sa propre version d'extraction.
- Interface : « Importer un livre (PDF, EPUB ou texte) », un seul champ, dans le style existant.
- Erreurs expliquées au lecteur : EPUB protégé par DRM (`META-INF/encryption.xml`) refusé avec une explication ; fichier vide ou illisible traité comme un PDF sans texte.
- Dépendance : ajouter `rubyzip` au Gemfile (déjà installé comme dépendance indirecte). Nokogiri est fourni par Rails.
- Tests : petits EPUB et TXT générés pendant les tests (structure, pages, sommaire, identité, DRM, encodage), puis un import de bout en bout avec l'IA simulée.

## À valider avant implémentation

1. Taille des pages virtuelles (environ 1 800 caractères) : elle alimente le nombre de pages de la fiche, les références de passages et les positions de lecture.
2. Ajout de `rubyzip` au Gemfile.
3. DRM hors périmètre.

Validation réelle prévue : *Le Tour du monde en quatre-vingts jours* en EPUB (Gutenberg), découpage comparé à celui du PDF.
