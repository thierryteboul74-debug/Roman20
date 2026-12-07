# Roman 2.0 : transfert d'un livre DÉJÀ TRAITÉ d'une base à une autre (export puis import), pour ne
# pas repayer le pipeline (embeddings, résumés, extraction du graphe).
#
# Contenu d'un export (fichier JSON compressé, .roman.json.gz) :
#   - la fiche du livre (Transfer::BookSheet) : titre, auteur, métadonnées, genres, couvertures ; à l'import,
#     le livre est créé s'il n'existe pas déjà (même titre) dans la base d'arrivée ;
#   - la version de corpus scellée du graphe actif : texte, chapitres, chunks macro/méso/micro et embeddings ;
#   - les résumés de ce corpus (chapitres, épisodes macro, synopsis) ;
#   - le graphe actif : extractions, entités, alias, mentions, relations et preuves ;
#   - les runs et les appels IA (llm_calls) de ces traitements : traçabilité ET cache (une requête
#     identique ne sera jamais repayée dans la base d'arrivée).
# Ne sont PAS exportés : les dépenses (ai_spend_entries, propres au budget de la base d'origine),
# les graphes archivés ou abandonnés, les conversations.
module Roman
  module Transfer
    FORMAT = "roman-book-export".freeze
    FORMAT_VERSION = 1

    class Error < StandardError; end

    module_function

    # Colonnes réellement stockées (sans les colonnes générées par PostgreSQL : search_vector, confidence_score).
    def stored_columns(model)
      model.columns.reject(&:virtual?).map(&:name)
    end
  end
end
