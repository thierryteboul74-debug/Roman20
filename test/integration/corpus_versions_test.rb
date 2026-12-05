require "test_helper"

# Écran de contrôle de l'import : dépôt du PDF, analyse gratuite, lancement en arrière-plan,
# suivi de chaque étape du pipeline (faux client IA : aucun appel réel).
class CorpusVersionsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  setup do
    @user = User.create!(email: "import-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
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
    assert_enqueued_with(job: Roman::ProcessBookJob, args: [@book.id, blob.id, 3, "auto", false]) do
      post launch_book_corpus_versions_path(@book), params: { blob: blob.signed_id, mode: "partial", limit: 3 }
    end
    assert_redirected_to %r{/corpus_versions/waiting\?.*sha=#{Digest::SHA256.file(tiny_pdf_path).hexdigest}}
    follow_redirect!
    assert_response :success
    assert_match "Préparation du PDF", response.body
    assert_select "meta[http-equiv=refresh][content='3']"
  end

  test "page d'attente : bascule vers le suivi dès que la version existe, message si rien ne démarre" do
    sha = Digest::SHA256.file(tiny_pdf_path).hexdigest
    since = Time.current.to_i
    get waiting_book_corpus_versions_path(@book, sha: sha, since: since)
    assert_response :success

    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path, extraction_limit: 1)
    corpus = @book.corpus_versions.last
    get waiting_book_corpus_versions_path(@book, sha: sha, since: since)
    assert_redirected_to book_corpus_version_path(@book, corpus)

    get waiting_book_corpus_versions_path(@book, sha: "0" * 64, since: 5.minutes.ago.to_i)
    assert_match "probablement pas démarré", response.body
    assert_select "meta[http-equiv=refresh]", count: 0
  end

  test "suivi en direct : panneau rafraîchi, étape en cours, avancement, puis reprise après arrêt" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path, extraction_limit: 1)
    corpus = @book.corpus_versions.last
    micro = corpus.chunks.micro.count

    get book_corpus_version_path(@book, corpus)
    assert_select "turbo-frame#corpus_progress[data-controller=frame-refresh]"

    get progress_book_corpus_version_path(@book, corpus)
    assert_response :success
    assert_select "turbo-frame#corpus_progress"
    assert_match "Traitement en cours", response.body
    assert_match "1 / #{micro}", response.body
    assert_select "[data-progress-finished]", count: 0

    travel 10.minutes do
      get progress_book_corpus_version_path(@book, corpus)
      assert_match "Traitement arrêté avant la fin", response.body
    end
  end

  test "traitement terminé : le panneau signale la fin et n'est plus affiché" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    corpus = @book.corpus_versions.last
    get progress_book_corpus_version_path(@book, corpus)
    assert_select "[data-progress-finished]"
    get book_corpus_version_path(@book, corpus)
    assert_select "turbo-frame#corpus_progress", count: 0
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
    assert_select "a[href=?]", book_graph_path(@book), text: /Explorer ce graphe/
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

  test "corpus d'un pipeline antérieur : bannière, analyse en mode retraitement, lancement qui remplace le graphe" do
    sha = Digest::SHA256.file(tiny_pdf_path).hexdigest
    corpus = sealed_corpus!(@book, sha: sha)
    ActiveStorage::Attachment.insert!({ name: "pdf", record_type: "CorpusVersion", record_id: corpus.id, created_at: Time.current,
                                        blob_id: ActiveStorage::Blob.create_and_upload!(io: File.open(tiny_pdf_path), filename: "tour.pdf").id })

    get book_corpus_version_path(@book, corpus)
    assert_match "version antérieure du pipeline", response.body
    blob = corpus.reload.pdf.blob

    get preview_book_corpus_versions_path(@book, blob: blob.signed_id, reprocess: 1)
    assert_response :success
    assert_match "nouvelle version du corpus", response.body
    assert_select "input[name=reprocess][value='1']"

    assert_enqueued_with(job: Roman::ProcessBookJob, args: [@book.id, blob.id, nil, "always", true]) do
      post launch_book_corpus_versions_path(@book), params: { blob: blob.signed_id, mode: "full", reprocess: "1" }
    end
  end

  test "étape nettoyage : indique si le nettoyage actuel redonne le texte du corpus" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    corpus = @book.corpus_versions.last
    get book_corpus_version_path(@book, corpus, step: "nettoyage")
    assert_match "aucun retraitement nécessaire", response.body
    get book_corpus_version_path(@book, corpus)
    assert_no_match "version antérieure du pipeline", response.body
  end

  test "reprise d'un traitement inachevé (essai partiel)" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path, extraction_limit: 1)
    corpus = @book.corpus_versions.last
    assert Roman::CorpusReport.new(corpus).steps.find { |s| s.key == "graphe" }.status != :done

    assert_enqueued_with(job: Roman::ProcessBookJob, args: [@book.id, corpus.pdf.blob.id, nil, "auto", false]) do
      post resume_book_corpus_version_path(@book, corpus)
    end
  end

  test "un livre d'un autre utilisateur est introuvable" do
    other = roman_book!
    get new_book_corpus_version_path(other)
    assert_response :not_found
  end
end
