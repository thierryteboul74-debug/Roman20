require "test_helper"

# Résumés de chapitres et synopsis (étape 4.5) : production, idempotence, insertion seule.
class Roman::SummariesTest < ActiveSupport::TestCase
  setup do
    @corpus = Roman::Ingestion::Importer.call(book: roman_book!, pdf_path: tiny_pdf_path)
    Roman::Ingestion::Embedder.call(@corpus)
    @corpus.seal!
  end

  test "un résumé par chapitre + un synopsis, vectorisés, tracés par un run summarization" do
    stats = Roman::Summaries::Summarizer.call(@corpus)
    assert_equal({ chapters: @corpus.chapters.count, book: 1 }, stats)
    summaries = @corpus.corpus_summaries
    assert summaries.all? { |s| s.embedding.present? && s.llm_call&.purpose == "summary" && s.llm_call.status == "succeeded" }
    assert_equal @corpus.chapters.order(:position).pluck(:id), summaries.chapters.pluck(:chapter_id)
    run = summaries.first.pipeline_run
    assert_equal %w[summarization succeeded], [run.kind, run.status]
    synopsis = summaries.book.sole
    assert_match "Synopsis", synopsis.context_text
    assert synopsis.structured["itinerary"].any? { |step| step["place"] == "Suez" }, "itinéraire conservé en base"
    assert_no_match(/Itinéraire du récit/, synopsis.context_text)
  end

  test "relance : rien n'est refait ni repayé" do
    Roman::Summaries::Summarizer.call(@corpus)
    calls = @fake_ai.calls.dup
    assert_no_difference %w[CorpusSummary.count LlmCall.count AiSpendEntry.count PipelineRun.count] do
      Roman::Summaries::Summarizer.call(@corpus)
    end
    assert_equal calls, @fake_ai.calls
  end

  test "insertion seule : un résumé ne peut être ni modifié ni supprimé" do
    Roman::Summaries::Summarizer.call(@corpus)
    id = @corpus.corpus_summaries.first.id
    assert_db_rejects(/insertion seule/) { CorpusSummary.where(id: id).update_all(content: "autre") }
    assert_db_rejects(/insertion seule/) { CorpusSummary.where(id: id).delete_all }
  end

  test "nouveau prompt de résumé : la dernière série complète reste servie tant que la nouvelle ne l'est pas" do
    old = "b" * 64
    summarizer = Roman::Summaries::Summarizer.new(@corpus, Roman::Ai::Gateway.new, ->(_msg) {})
    summarizer.instance_variable_set(:@sha, old) # série produite par un prompt antérieur
    summarizer.call
    current = Roman::Summaries::Prompt.sha256
    served = -> { Roman::Rag::Retriever.chapter_summaries(@corpus).distinct.pluck(:prompt_sha256) }
    assert_equal [old], served.call, "aucun résumé au prompt courant : l'ancienne série complète est servie"

    Roman::Summaries::Summarizer.call(@corpus)
    assert_equal [current], served.call, "série courante complète : elle est servie"
    expected = @corpus.chapters.count
    assert_equal current, Roman::Rag::Retriever.served_prompt_sha(@corpus, current, level: "chapter", expected: expected)
    assert_equal current, Roman::Rag::Retriever.served_prompt_sha(@corpus, current, level: "chapter", expected: expected + 1),
                 "aucune série complète : le prompt courant, s'il a des résumés"
    assert_equal current, Roman::Rag::Retriever.served_prompt_sha(@corpus, "c" * 64, level: "chapter", expected: expected),
                 "prompt inconnu : la série complète la plus récente"
  end

  test "un corpus non scellé ne peut pas recevoir de résumé" do
    corpus = sealed_corpus!(roman_book!, seal: false)
    run = PipelineRun.create!(book: corpus.book, corpus_version: corpus, kind: "summarization", started_at: Time.current)
    assert_db_rejects(/n'est pas scellée/) do
      CorpusSummary.create!(corpus_version: corpus, pipeline_run: run, level: "book", position: 0, content: "x",
                            model: "gpt-4o-mini", prompt_version: "v", prompt_sha256: "a" * 64)
    end
  end

  test "résumés d'épisodes : un par chunk macro, prompt distinct, les résumés de chapitres restent valides" do
    Roman::Summaries::Summarizer.call(@corpus)
    chapters = @corpus.corpus_summaries.where(level: "chapter").pluck(:id)
    assert_equal @corpus.chunks.macro.count, Roman::Summaries::MacroSummarizer.call(@corpus)
    macros = @corpus.corpus_summaries.macros
    assert_equal @corpus.chunks.macro.order(:position).pluck(:id), macros.order(:position).pluck(:chunk_id)
    assert macros.all? { |m| m.embedding.present? && m.prompt_sha256 == Roman::Summaries::Prompt.macro_sha256 }
    assert_equal chapters, @corpus.corpus_summaries.where(level: "chapter").pluck(:id)
    assert_no_difference %w[CorpusSummary.count LlmCall.count] do
      Roman::Summaries::MacroSummarizer.call(@corpus)
    end
  end

  test "pipeline : résumés de chapitres, d'épisodes et synopsis produits automatiquement" do
    book = roman_book!
    Roman::Pipeline.process!(book: book, pdf_path: tiny_pdf_path)
    corpus = book.corpus_versions.sole
    assert_equal %w[book chapter macro], corpus.corpus_summaries.distinct.pluck(:level).sort
  end

  test "épisode hors récit (résumé vide) : enregistré sans vecteur, jamais injecté" do
    fake = @fake_ai
    fake.define_singleton_method(:chapter_summary) do |prompt|
      super(prompt).merge("summary" => prompt.include?("chapitre II ") ? "" : "Résumé")
    end
    Roman::Summaries::MacroSummarizer.call(@corpus)
    macros = @corpus.corpus_summaries.macros.includes(chunk: :chapter).to_a
    empty, narrative = macros.partition { |m| m.chunk.chapter.title == "II" }
    assert empty.any? && narrative.any?
    assert empty.all? { |m| m.embedding.nil? && m.content == Roman::Summaries::Summarizer::NO_CONTENT }
    assert narrative.all? { |m| m.embedding.present? }
  end

  test "parties hiérarchiques : 0 chunk pour un séparateur de partie, résumé agrégé depuis ses chapitres" do
    pdf = TinyPdf.write(Rails.root.join("tmp/roman_parts_#{SecureRandom.hex(4)}.pdf").to_s,
                        [["PREMIERE PARTIE", "", "LE MONDE DES OMBRES", "", "I", "", *PAGE],
                         ["II", "", *PAGE]])
    book = roman_book!
    corpus = Roman::Ingestion::Importer.call(book: book, pdf_path: pdf)
    part = corpus.chapters.parts.sole
    assert_equal "PREMIERE PARTIE — LE MONDE DES OMBRES", part.title
    assert_equal 0, part.chunks.count
    assert_equal %w[I II], part.children.pluck(:title)

    prompts = []
    @fake_ai.define_singleton_method(:complete_json) do |model:, system:, prompt:, schema:, max_tokens:|
      prompts << [system, prompt]
      super(model: model, system: system, prompt: prompt, schema: schema, max_tokens: max_tokens)
    end

    Roman::Ingestion::Embedder.call(corpus)
    corpus.seal!
    Roman::Summaries::Summarizer.call(corpus)

    part_summary = corpus.corpus_summaries.find_by(level: "chapter", chapter: part)
    assert part_summary.present?
    assert part_summary.embedding.present?
    part_system, part_prompt = prompts.find { |_, p| p.include?("Partie : PREMIERE PARTIE") }
    assert_equal Roman::Summaries::Prompt::PART_SYSTEM, part_system
    assert_includes part_prompt, "### I"
    assert_includes part_prompt, "### II"
  ensure
    File.delete(pdf) if pdf && File.exist?(pdf)
  end
end
