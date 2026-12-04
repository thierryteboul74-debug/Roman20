# Roman 2.0 : recherche de la fiche d'un livre dans Open Library (API publique, sans clé).
#   1. IDENTIFICATION : chaque titre candidat (Roman::Catalog::PdfIdentity) est cherché ; une œuvre n'est
#      retenue que si son titre correspond ET si son auteur est confirmé par le PDF (page de titre ou
#      métadonnées). Un auteur contredit par le PDF élimine l'œuvre (ex. un essai SUR « Da Vinci Code »).
#   2. ÉDITIONS : éditions des œuvres de cet auteur, dans la langue du PDF, au titre concordant, avec couverture.
#      Les traductions sont souvent rattachées à l'œuvre originale (« Alice's Adventures in Wonderland ») :
#      plusieurs œuvres du même auteur sont donc examinées.
#   3. COUVERTURE : les meilleures éditions sont vérifiées une à une (HTTP 200, type image, dimensions
#      réelles, format portrait) ; la meilleure est retenue. Aucune couverture satisfaisante -> nil.
# Couverture et année viennent de la MÊME édition. Rien n'est inventé : une information absente reste nil.
# Pur calcul : aucune écriture en base (voir Roman::Catalog::Enricher).
module Roman
  module Catalog
    class OpenLibrary
      BASE = "https://openlibrary.org".freeze
      COVERS = "https://covers.openlibrary.org/b/id/%d-L.jpg".freeze # plus grand format servi par Open Library
      SOURCE = "open_library".freeze

      MAX_QUERIES = 3        # titres candidats cherchés
      MAX_WORKS = 3          # œuvres dont on examine les éditions
      MAX_EDITIONS = 1000    # éditions lues par œuvre (une page de l'API)
      MAX_COVER_CHECKS = 8   # couvertures téléchargées et vérifiées
      TITLE_MATCH = 0.75     # similarité minimale d'un titre (0..1)

      # Couverture acceptable : portrait, assez grande, pas une image vide ou presque unie.
      MIN_WIDTH = 250
      MIN_HEIGHT = 400
      RATIO = (0.55..0.85)
      MIN_BYTES_PER_PIXEL = 0.04
      GOOD_SIZE = [500, 800].freeze # largeur, hauteur à partir desquelles la qualité est « bonne »

      SELF_PUBLISHED = Regexp.union(["independently published", "createspace", "lulu", "books on demand",
                                     "kessinger", "forgotten books", "bibliolife", "nabu", "wentworth",
                                     "hansebooks", "ligaran", "culturea", "anboco"]).then { |r| Regexp.new(r.source, Regexp::IGNORECASE) }

      def initialize(http: Http.new, log: ->(_msg) {})
        @http = http
        @log = log
      end

      # candidates : [{ "title", "source", "score" }] ; author_hint : auteur lu dans le PDF (ou nil)
      def lookup(candidates:, author_hint: nil, title_page_text: nil, language: nil)
        @author_hint = author_hint
        @evidence = Text.normalize([title_page_text, author_hint].join(" "))
        @language = language
        match = identify(Array(candidates).first(MAX_QUERIES))
        return { "identity" => nil, "edition" => nil, "cover" => nil } unless match

        editions = candidate_editions(match)
        cover, edition = best_cover(editions)
        { "identity" => identity_hash(match, edition), "edition" => edition && edition_hash(edition), "cover" => cover }
      end

      private

      # --- 1. Identification -------------------------------------------------------------------------

      Match = Struct.new(:doc, :candidate, :author, :title_similarity, :author_confirmed, :score, :docs,
                         keyword_init: true)

      def identify(candidates)
        matches = candidates.flat_map do |candidate|
          docs = search(candidate["title"])
          docs.filter_map { |doc| score_work(doc, candidate, docs) }
        end
        best = matches.max_by(&:score)
        @log.call("Open Library : #{best ? "« #{best.doc['title']} » (#{best.author})" : 'aucune œuvre reconnue'}")
        best
      end

      def search(title)
        params = { q: title, fields: "key,title,author_name,edition_count", limit: 10 }
        params[:author] = @author_hint if @author_hint.present?
        docs = @http.get_json("#{BASE}/search.json?#{params.to_query}")&.dig("docs") || []
        if docs.empty? && params.key?(:author) # auteur du PDF mal orthographié : on réessaie sans lui
          docs = @http.get_json("#{BASE}/search.json?#{params.except(:author).to_query}")&.dig("docs") || []
        end
        docs
      end

      def score_work(doc, candidate, docs)
        similarity = Text.similarity(candidate["title"], doc["title"])
        author = Array(doc["author_name"]).find { |name| author_in_pdf?(name) }
        # Traduction rattachée à l'œuvre originale (« Bilbo le Hobbit » -> « The Hobbit ») : acceptée seulement
        # en tête des résultats et avec un auteur confirmé ; le titre des éditions devra ensuite concorder.
        translation = similarity < TITLE_MATCH
        return if translation && (author.nil? || docs.index(doc).to_i >= 2)
        return if author.nil? && @author_hint.present? # auteur contredit par le PDF
        return if author.nil? && similarity < 0.9

        author ||= Array(doc["author_name"]).first
        return if author.blank?

        score = (translation ? 0.0 : 2.0 * similarity) + (author_in_pdf?(author) ? 2.0 : 0.0) + (candidate["score"].to_f / 4) +
                (0.3 * Math.log10(doc["edition_count"].to_i + 1)) - (translation ? 1.0 : 0.0)
        Match.new(doc: doc, candidate: candidate, author: author, title_similarity: similarity,
                  author_confirmed: author_in_pdf?(author), score: score, docs: docs)
      end

      # Le nom de famille (dernier mot) figure dans la page de titre ou les métadonnées du PDF.
      def author_in_pdf?(name)
        last = Text.words(Text.display_name(name)).last
        last.present? && last.length >= 3 && @evidence.split.include?(last)
      end

      # --- 2. Éditions ---------------------------------------------------------------------------------

      def candidate_editions(match)
        same_author = match.docs.select do |doc|
          Array(doc["author_name"]).any? do |n|
            Text.similarity(n, match.author) >= 0.8
          end
        end
        works = ([match.doc] + same_author.sort_by { |doc| -doc["edition_count"].to_i }).uniq { |doc| doc["key"] }
        title = match.candidate["title"]
        works.first(MAX_WORKS).flat_map { |work| editions_of(work) }
             .uniq { |edition| edition["key"] }
             .filter_map { |edition| score_edition(edition, title) }
             .sort_by { |edition| -edition["_score"] }
      end

      def editions_of(work)
        @http.get_json("#{BASE}#{work['key']}/editions.json?limit=#{MAX_EDITIONS}")&.dig("entries") || []
      rescue Http::Error => e
        @log.call("Open Library : éditions de #{work['key']} indisponibles (#{e.message})")
        []
      end

      def score_edition(edition, title)
        cover_id = Array(edition["covers"]).find { |id| id.to_i.positive? }
        return unless cover_id

        similarity = Text.similarity(title, edition["title"])
        return if similarity < TITLE_MATCH

        languages = Array(edition["languages"]).map { |l| l["key"].to_s.split("/").last }
        return if @language && languages.any? && !languages.include?(@language)
        return if @language && languages.empty? && similarity < 0.9

        year = edition["publish_date"].to_s[/\b(1[5-9]|20)\d{2}\b/]&.to_i
        score = 2.0 * similarity
        score += year_score(year)
        score -= 1.5 if Array(edition["publishers"]).join(" ").match?(SELF_PUBLISHED)
        score += 0.2 if edition["number_of_pages"].to_i.positive?
        score += 0.3 if Array(edition["isbn_13"]).any? || Array(edition["isbn_10"]).any?
        edition.merge("_cover_id" => cover_id.to_i, "_year" => year, "_score" => score.round(3),
                      "_title_similarity" => similarity)
      end

      # Éditions récentes privilégiées : les très anciennes ont souvent des couvertures dégradées.
      def year_score(year)
        return 0.0 if year.nil?
        return 1.0 if year >= 1980
        return 0.5 if year >= 1950

        year < 1930 ? -1.0 : 0.0
      end

      # --- 3. Couverture -------------------------------------------------------------------------------

      def best_cover(editions)
        checked = editions.first(MAX_COVER_CHECKS).filter_map do |edition|
          cover = check_cover(edition["_cover_id"])
          [cover, edition] if cover
        end
        @log.call("Open Library : #{checked.size}/#{[editions.size, MAX_COVER_CHECKS].min} couvertures valides")
        checked.max_by { |cover, edition| edition["_score"] + [cover["height"] / 1000.0, 0.6].min } || [nil, nil]
      end

      # Vérifie l'URL exacte qui sera enregistrée : code HTTP, type MIME, dimensions réelles, format portrait.
      def check_cover(cover_id)
        url = format(COVERS, cover_id)
        response = @http.get(url)
        return reject(url, "HTTP #{response.status}") unless response.status == 200
        return reject(url, "type #{response.content_type}") unless response.content_type.start_with?("image/")

        info = ImageInfo.read(response.body)
        return reject(url, "image illisible") unless info
        if info.width < MIN_WIDTH || info.height < MIN_HEIGHT
          return reject(url,
                        "trop petite (#{info.width}×#{info.height})")
        end
        return reject(url, "format non portrait") unless RATIO.cover?(info.width.to_f / info.height)
        if response.body.bytesize < MIN_BYTES_PER_PIXEL * info.width * info.height
          return reject(url,
                        "image quasi vide")
        end

        { "source" => SOURCE, "url" => url, "final_url" => response.final_url, "cover_id" => cover_id,
          "content_type" => response.content_type, "width" => info.width, "height" => info.height,
          "bytes" => response.body.bytesize, "quality" => quality(info), "checked_at" => Time.current.iso8601 }
      rescue Http::Error => e
        reject(url, e.message)
      end

      def quality(info)
        info.width >= GOOD_SIZE[0] && info.height >= GOOD_SIZE[1] ? "bonne" : "moyenne"
      end

      def reject(url, reason)
        @log.call("Couverture écartée #{url} : #{reason}")
        nil
      end

      # --- Résultat ------------------------------------------------------------------------------------

      # Titre retenu : celui de l'édition s'il reprend la formulation du PDF, sinon celui du PDF.
      def identity_hash(match, edition)
        candidate = match.candidate["title"]
        title = edition && Text.similarity(edition["title"], candidate) >= 0.9 ? edition["title"] : candidate
        similarity = [match.title_similarity, edition ? Text.similarity(edition["title"], candidate) : 0.0].max
        confidence = if match.author_confirmed && similarity >= 0.9 then "haute"
                     elsif match.author_confirmed || similarity >= 0.9 then "moyenne"
                     else "faible"
                     end
        { "source" => SOURCE, "work_key" => match.doc["key"], "work_title" => match.doc["title"],
          "title" => Text.display_title(title), "author" => Text.display_name(match.author),
          "author_confirmed_by_pdf" => match.author_confirmed, "matched_candidate" => candidate,
          "candidate_source" => match.candidate["source"], "title_similarity" => similarity,
          "confidence" => confidence }
      end

      def edition_hash(edition)
        { "source" => SOURCE, "key" => edition["key"], "url" => "#{BASE}#{edition['key']}",
          "title" => edition["title"], "publishers" => Array(edition["publishers"]),
          "publish_date" => edition["publish_date"], "publication_year" => edition["_year"],
          "number_of_pages" => edition["number_of_pages"],
          "isbn" => Array(edition["isbn_13"]).first || Array(edition["isbn_10"]).first,
          "languages" => Array(edition["languages"]).map { |l| l["key"].to_s.split("/").last } }
      end
    end
  end
end
