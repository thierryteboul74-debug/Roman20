# Roman 2.0 : transfert d'un livre DÉJÀ TRAITÉ d'une base à une autre (export puis import), pour ne
# pas repayer le pipeline (embeddings, résumés, extraction du graphe).
#
# Contenu d'un export (fichier JSON compressé, .roman.json.gz) : ce que l'application SERT pour ce livre, rien de plus.
#   - la fiche du livre (Transfer::BookSheet) : titre, auteur, métadonnées, genres, couvertures ; à l'import,
#     le livre est créé s'il n'existe pas déjà (même PDF, sinon même titre) dans la base d'arrivée ;
#   - la version de corpus scellée du graphe actif : texte, chapitres, chunks macro/méso/micro et embeddings ;
#   - les résumés EN SERVICE de ce corpus (chapitres et synopsis, épisodes macro) : les séries remplacées restent ;
#   - le graphe actif : extractions, entités, alias, mentions, relations et preuves ;
#   - le Narrative Backbone actif de ce graphe : fiches personnages (format 2), registre des événements avec
#     participants et preuves (format 3) ;
#   - les runs et les appels IA (llm_calls) de ces traitements : traçabilité ET cache (une requête
#     identique ne sera jamais repayée dans la base d'arrivée).
# Ne sont PAS exportés : les dépenses (ai_spend_entries, propres au budget de la base d'origine), les graphes,
# backbones et séries de résumés remplacés, les conversations.
#
# Import (Transfer::Importer) : livre absent ou PDF jamais traité -> import complet ; même PDF, même découpage
# et même graphe déjà présents -> mise à jour (séries de résumés et fiches manquantes seulement) ; même PDF retraité
# depuis -> remplacement par la version la plus récente (l'ancienne reste en base, archivée).
module Roman
  module Transfer
    FORMAT = "roman-book-export".freeze
    FORMAT_VERSION = 4          # 2 : Narrative Backbone, résumés en service seulement ; 3 : registre des événements ;
    READABLE_VERSIONS = [1, 2, 3, 4].freeze # 4 : embranchements du What If
    EXTENSION = ".roman.json.gz".freeze

    class Error < StandardError; end
    # Rien à importer : ce livre est déjà dans cet état dans la base d'arrivée (ce n'est pas une panne).
    class UpToDate < Error; end

    module_function

    # Colonnes réellement stockées (sans les colonnes générées par PostgreSQL : search_vector, confidence_score).
    def stored_columns(model)
      model.columns.reject(&:virtual?).map(&:name)
    end

    # Deux versions de corpus sont interchangeables (mêmes chapitres, mêmes chunks aux mêmes positions) si elles
    # viennent du même PDF, avec les mêmes versions d'extraction, de nettoyage et de découpage, et le même texte.
    def fingerprint(corpus_row, chapters_count, chunk_counts)
      Digest::SHA256.hexdigest([
        *corpus_row.values_at("source_sha256", "extractor_version", "cleaning_version", "chunker_version"),
        Digest::SHA256.hexdigest(corpus_row["content"].to_s), chapters_count,
        *%w[macro meso micro].map { |level| chunk_counts[level].to_i }
      ].join("\u0000"))
    end

    def corpus_fingerprint(corpus)
      fingerprint(corpus.attributes.slice("source_sha256", "extractor_version", "cleaning_version", "chunker_version",
                                          "content"),
                  corpus.chapters.count, corpus.chunks.group(:level).count)
    end

    # Contenu d'un fichier d'export ; Error s'il n'est ni gzip ni JSON, ou d'un format inconnu (fichier déposé
    # par erreur, export d'une version future de l'application).
    def read(path)
      check_format!(JSON.parse(Zlib::GzipReader.open(path.to_s, &:read)))
    rescue Zlib::Error, JSON::ParserError => e
      raise Error, "fichier illisible : ce n'est pas un export Roman 2.0 (#{e.class.name.demodulize})"
    end

    def check_format!(data)
      return data if data.is_a?(Hash) && data["format"] == FORMAT && READABLE_VERSIONS.include?(data["format_version"])

      found = data.is_a?(Hash) ? "#{data['format']} v#{data['format_version']}" : data.class.name
      raise Error, "fichier non reconnu (format #{found})"
    end

    # Nom de fichier d'export d'un livre : « le-tour-du-monde-en-quatre-vingts-jours.roman.json.gz »
    def filename(book) = "#{book.title.parameterize.presence || "livre-#{book.id}"}#{EXTENSION}"
  end
end
