require "test_helper"

# Écran de contrôle de l'import : dépôt du PDF, analyse gratuite, lancement en arrière-plan,
# suivi de chaque étape du pipeline (faux client IA : aucun appel réel).
class CorpusVersionsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  setup do
    @user = User.create!(email: "import-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @book = roman_book!
    @user.books << @book
    sign_in @user
  end

  def upload
    Rack::Test::UploadedFile.new(tiny_pdf_path, "application/pdf", original_filename: "tour.pdf")
  end

  test "nouveau PDF : analyse gratuite puis lancement du traitement en arrière-plan" do
    get new_book_corpus_version_path(@book)
    assert_response :success

    post book_corpus_versions_path(@book), params: { pdf: upload }
    assert_redirected_to %r{/corpus_versions/preview\?blob=}
    follow_redirect!
    assert_response :success
    assert_match "Extraction du Knowledge Graph", response.body
    assert_equal 0, LlmCall.count

    blob = ActiveStorage::Blob.order(:id).last
    assert_enqueued_with(job: Roman::ProcessBookJob, args: [@book.id, blob.id, 3, "auto"]) do
      post launch_book_corpus_versions_path(@book), params: { blob: blob.signed_id, mode: "partial", limit: 3 }
    end
    assert_redirected_to book_corpus_versions_path(@book)
  end

  test "fichier non PDF refusé" do
    file = Rack::Test::UploadedFile.new(StringIO.new("bonjour"), "text/plain", original_filename: "note.txt")
    post book_corpus_versions_path(@book), params: { pdf: file }
    assert_redirected_to new_book_corpus_version_path(@book)
  end

  test "le job exécute le pipeline et supprime le fichier déposé une fois copié" do
    blob = ActiveStorage::Blob.create_and_upload!(io: File.open(tiny_pdf_path), filename: "tour.pdf")
    Roman::ProcessBookJob.perform_now(@book.id, blob.id, nil, "auto")
    corpus = @book.corpus_versions.last
    assert_equal "sealed", corpus.status
    assert corpus.pdf.attached?
    assert_equal "active", corpus.graph_versions.last.activation_state
  end

  test "PDF déjà traité : aucun nouveau traitement, chaque étape s'affiche" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    corpus = @book.corpus_versions.last

    assert_no_enqueued_jobs do
      post book_corpus_versions_path(@book), params: { pdf: upload }
    end
    assert_redirected_to book_corpus_version_path(@book, corpus)

    get book_corpus_versions_path(@book)
    assert_response :success
    get book_corpus_version_path(@book, corpus)
    assert_response :success
    Roman::CorpusReport::STEP_LABELS.each_key do |step|
      get book_corpus_version_path(@book, corpus, step: step)
      assert_response :success, "étape #{step}"
    end
    get book_corpus_version_path(@book, corpus, step: "graphe")
    assert_match "Phileas Fogg", response.body
    get pipeline_path
    assert_response :success
  end

  test "livre importé sans PDF (version scellée) : le PDF déposé est rattaché sans modifier le corpus" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    corpus = @book.corpus_versions.last
    corpus.pdf_attachment.delete # simule roman:import, qui ne transfère pas le PDF
    updated_at = corpus.reload.updated_at
    refute corpus.pdf.attached?

    post book_corpus_versions_path(@book), params: { pdf: upload }
    assert_redirected_to book_corpus_version_path(@book, corpus)
    assert corpus.reload.pdf.attached?
    assert_equal updated_at, corpus.updated_at
    assert_equal "sealed", corpus.status

    get book_corpus_version_path(@book, corpus, step: "nettoyage")
    assert_response :success
    assert_match "Phileas", response.body
  end

  test "reprise d'un traitement inachevé (essai partiel)" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path, extraction_limit: 1)
    corpus = @book.corpus_versions.last
    assert Roman::CorpusReport.new(corpus).steps.find { |s| s.key == "graphe" }.status != :done

    assert_enqueued_with(job: Roman::ProcessBookJob, args: [@book.id, corpus.pdf.blob.id, nil, "auto"]) do
      post resume_book_corpus_version_path(@book, corpus)
    end
  end

  test "un livre d'un autre utilisateur est introuvable" do
    other = roman_book!
    get new_book_corpus_version_path(other)
    assert_response :not_found
  end
end
