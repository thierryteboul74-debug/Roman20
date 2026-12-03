require Rails.root.join("lib/roman_pipeline/document_pipeline").to_s

# Roman 2.0 : texte BRUT (extrait du PDF) et texte NETTOYÉ, page par page, pour l'écran de contrôle.
# Recalculé localement à partir du PDF attaché à la version de corpus (aucun appel IA, quelques secondes) ;
# les derniers résultats sont gardés en mémoire pour naviguer de page en page sans tout recalculer.
module Roman
  class CleaningPreview
    Result = Struct.new(:pages, :raw_chars, :cleaned_chars, :extraction_version, :cleaning_version, :cleaned_sha256,
                        keyword_init: true) do
      # Le nettoyage ACTUEL redonne-t-il exactement le texte enregistré dans ce corpus ?
      def same_text_as?(corpus) = cleaned_sha256 == Digest::SHA256.hexdigest(corpus.content.to_s)
    end

    CACHE_SIZE = 3
    @cache = {}
    @mutex = Mutex.new

    class << self
      # nil si la version de corpus n'a pas de PDF attaché (livre importé par roman:import).
      def for(corpus)
        return unless corpus.pdf.attached?

        key = corpus.source_sha256
        @mutex.synchronize { return @cache[key] if @cache.key?(key) }
        result = corpus.pdf.open { |file| build(file.path) }
        @mutex.synchronize do
          @cache.delete(@cache.keys.first) if @cache.size >= CACHE_SIZE
          @cache[key] = result
        end
      end

      def build(path)
        document = RomanPipeline::DocumentPipeline.build(path)
        Result.new(pages: document[:pages].map { |p| p.slice(:page, :raw_text, :cleaned_text) },
                   raw_chars: document[:raw_text].length, cleaned_chars: document[:cleaned_text].length,
                   extraction_version: document[:extraction_version], cleaning_version: document[:cleaning_version],
                   cleaned_sha256: Digest::SHA256.hexdigest(document[:cleaned_text]))
      end
    end
  end
end
