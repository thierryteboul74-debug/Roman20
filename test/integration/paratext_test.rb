require "test_helper"

# Paratexte d'édition (section-boundaries/8), constaté sur Le Tour du monde (Ebooks libres et gratuits) : la page
# de titre avec le sommaire et la notice « À propos de cette édition électronique » étaient chunkées, extraites
# dans le graphe, résumées par l'IA et proposées au lecteur comme des chapitres.
class Roman::ParatextTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  NOTICE = "À propos de cette édition électronique".freeze

  setup do
    @pdf = TinyPdf.write(
      Rails.root.join("tmp/roman_paratext_#{SecureRandom.hex(4)}.pdf").to_s,
      [["Jules Verne", "", "LE TOUR DU MONDE", "", "Table des matières", "",
        "I DANS LEQUEL PHILEAS FOGG ACCEPTE ..........2", "II OÙ PASSEPARTOUT EST CONVAINCU ..........3",
        "III OÙ FIX ENTRE EN SCÈNE ..........4", "#{NOTICE} ..........5"],
       ["I", "DANS LEQUEL PHILEAS FOGG ACCEPTE", "", *PAGE],
       ["II", "OÙ PASSEPARTOUT EST CONVAINCU", "", *PAGE],
       ["III", "OÙ FIX ENTRE EN SCÈNE", "", *PAGE],
       [NOTICE, "", "Texte libre de droits.", "", "Publication par le groupe : Ebooks libres et gratuits", "",
        "http://www.ebooksgratuits.com/"]],
      outline: [{ title: "Table des matières", page: 1 }, { title: "I DANS LEQUEL PHILEAS FOGG ACCEPTE", page: 2 },
                { title: "II OÙ PASSEPARTOUT EST CONVAINCU", page: 3 }, { title: "III OÙ FIX ENTRE EN SCÈNE", page: 4 },
                { title: NOTICE, page: 5 }]
    )
    @prompts = []
    prompts = @prompts
    @fake_ai.define_singleton_method(:complete_json) do |model:, system:, prompt:, schema:, max_tokens:|
      prompts << prompt
      super(model: model, system: system, prompt: prompt, schema: schema, max_tokens: max_tokens)
    end
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: @pdf)
    @corpus = @book.active_graph_version.corpus_version
    @preamble = @corpus.chapters.find_by!(title: Chapter::PREAMBLE_TITLE)
    @notice = @corpus.chapters.find_by!(title: NOTICE)
    @story = @corpus.chapters.order(:position).reject(&:outside_story?)
  end

  teardown { File.delete(@pdf) if @pdf && File.exist?(@pdf) }

  test "pipeline : sommaire et notice ni chunkés ni extraits, résumé vide sans appel IA, absents du synopsis" do
    assert_equal ["I DANS LEQUEL PHILEAS FOGG ACCEPTE", "II OÙ PASSEPARTOUT EST CONVAINCU",
                  "III OÙ FIX ENTRE EN SCÈNE"], @story.map(&:title)
    assert @notice.paratext?
    [@preamble, @notice].each do |chapter|
      assert_equal 0, chapter.chunks.count, chapter.title
      summary = @corpus.corpus_summaries.find_by!(level: "chapter", chapter: chapter)
      assert_equal Roman::Summaries::Summarizer::NO_CONTENT, summary.content
      assert_nil summary.llm_call_id, "aucun appel IA pour une page hors œuvre"
      assert_nil summary.embedding
    end
    assert @story.all? { |chapter| chapter.chunks.exists? }
    assert_equal @corpus.chapters.count, Roman::Rag::Retriever.chapter_summaries(@corpus).chapters.count,
                 "la série de résumés reste complète, donc servie"
    assert @prompts.none? { |prompt| prompt.include?("Ebooks libres") || prompt.include?("..........") },
           "ni la notice ni le sommaire ne sont envoyés à l'IA"
    book_prompt = @prompts.find { |prompt| prompt.start_with?("Résumés des chapitres") }
    assert_no_match(/#{NOTICE}|#{Chapter::PREAMBLE_TITLE}/, book_prompt)
  end

  test "lecteur : la notice n'est ni sur la frise, ni un marque-page possible, ni dans le résumé de l'histoire" do
    user = User.create!(email: "paratexte-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    sign_in user
    user.users_books.create!(book: @book)

    get book_graph_path(@book)
    assert_select ".book-strip__bar[title]", @story.size
    assert_select ".book-strip__bar[title*=?]", "propos de cette", 0

    patch book_bookmark_path(@book), params: { chapter: @notice.position }, as: :json
    assert_response :unprocessable_entity
    patch book_bookmark_path(@book), params: { chapter: @story.last.position }, as: :json
    assert_response :success

    get book_story_path(@book)
    assert_select "option", text: /propos de cette/, count: 0
    assert_select "option", text: /FIX ENTRE EN SCÈNE/

    chat = Chat.create!(book: @book, user: user, title: "Le pari")
    get book_chat_path(@book, chat)
    assert_select ".spoiler-menu option", text: /propos de cette/, count: 0
  end
end
