require "test_helper"

# Chapitres et résumés d'un livre, et tiroir des sources (passages, résumés détaillés).
class Roman::ChaptersTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @corpus = @book.active_graph_version.corpus_version
    sign_in User.create!(email: "chapitres-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
  end

  test "sans session : redirection vers la connexion" do
    sign_out :user
    get book_chapters_path(@book)
    assert_redirected_to new_user_session_path
  end

  test "synopsis, puis tous les chapitres dans l'ordre avec leurs épisodes, sans appel IA" do
    assert_no_difference -> { LlmCall.count } do
      get book_chapters_path(@book)
    end
    assert_response :success
    assert_select "details.chapter-item", @corpus.chapters.count + 1
    assert_select "details.chapter-item:first-child .citation--R", "R"
    ids = css_select("details.chapter-item[id]").map { |node| node["id"] }
    assert_equal @corpus.chapters.order(:position).map { |c| "chapter_#{c.id}" }, ids
    assert_select "a.citation--M[data-turbo-frame=source_drawer]", @corpus.chunks.macro.count
    assert_select "dialog turbo-frame#source_drawer"
  end

  test "un épisode s'ouvre dans le tiroir et mène à son texte intégral" do
    episode = @corpus.corpus_summaries.macros.first
    get book_summary_path(@book, episode), headers: { "Turbo-Frame" => "source_drawer" }
    assert_response :success
    assert_select "turbo-frame#source_drawer a[href=?]", book_passage_path(@book, episode.chunk)
  end

  test "un passage affiche son texte exact et un lien vers le passage parent" do
    passage = @corpus.chunks.meso.first
    get book_passage_path(@book, passage)
    assert_response :success
    assert_equal passage.content, css_select("turbo-frame#source_drawer .source-text").sole.text
    assert_select "turbo-frame#source_drawer a[href=?]", book_passage_path(@book, passage.parent)
  end

  test "le passage d'un autre livre est introuvable" do
    other, = finalized_graph!
    other.activate!
    get book_passage_path(other.book, @corpus.chunks.first)
    assert_response :not_found
  end

  test "le résumé d'un autre livre est introuvable" do
    other, = finalized_graph!
    other.activate!
    get book_summary_path(other.book, @corpus.corpus_summaries.first)
    assert_response :not_found
  end

  test "lecteur : chapitres réservés aux administrateurs ; tiroir des sources de l'Explorer ouvert (graphe finalisé)" do
    sign_in User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get book_chapters_path(@book)
    assert_redirected_to root_path
    get book_passage_path(@book, @corpus.chunks.first)
    assert_response :success
    get book_summary_path(@book, @corpus.corpus_summaries.first)
    assert_response :success
    get book_path(@book)
    assert_select "a[href=?]", book_chapters_path(@book), count: 0
  end

  test "livre sans graphe actif : retour à la page du livre, qui ne propose pas les résumés" do
    book = roman_book!
    get book_chapters_path(book)
    assert_redirected_to book_path(book)
    follow_redirect!
    assert_select "a[href=?]", book_chapters_path(book), count: 0
    get book_path(@book)
    assert_select "a[href=?]", book_chapters_path(@book)
  end
end
