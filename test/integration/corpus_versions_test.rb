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
    assert_match "d'après les titres reconnus dans le texte", response.body # PDF sans signets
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

  test "le job exécute le pipeline puis supprime le PDF déposé : seul le résultat est conservé" do
    blob = ActiveStorage::Blob.create_and_upload!(io: File.open(tiny_pdf_path), filename: "tour.pdf")
    perform_enqueued_jobs { Roman::ProcessBookJob.perform_now(@book.id, blob.id, nil, "auto") }
    corpus = @book.corpus_versions.last
    assert_equal "sealed", corpus.status
    assert_equal "active", corpus.graph_versions.last.activation_state
    refute ActiveStorage::Blob.exists?(blob.id)
    assert_empty ActiveStorage::Attachment.where(record: corpus)
  end

  test "échec du traitement : le PDF déposé est supprimé aussi" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("pas un PDF"), filename: "faux.pdf")
    perform_enqueued_jobs do
      assert_raises(StandardError) { Roman::ProcessBookJob.perform_now(@book.id, blob.id, nil, "auto") }
    end
    refute ActiveStorage::Blob.exists?(blob.id)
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
    get book_corpus_version_path(@book, corpus, step: "structure")
    assert_match "Qualité du découpage", response.body
    assert_select "tr.table-danger", 0
    get book_corpus_version_path(@book, corpus, step: "graphe")
    assert_match "Phileas Fogg", response.body
    assert_select "a[href=?]", book_graph_path(@book), text: /Explorer ce graphe/
    get pipeline_path
    assert_response :success
    # Style de l'application (plus de feuille roman_design) ; titre complet au survol, coupé à l'affichage
    assert_select ".rds", 0
    assert_select ".page .pipeline-list .pipeline-row .pipeline-row__title[title=?]", @book.title, text: @book.title
    assert_select ".pipeline-row .pipeline-steps .pipeline-steps__dot", 7
    assert_select ".pipeline-row .pipeline-status"
    assert_select ".pipeline-row a[href=?]", new_book_corpus_version_path(@book), text: "Importer un PDF"
  end

  test "découpage défaillant (sommaire pris pour des chapitres) : signalé sur le Pipeline et à l'étape Structure" do
    corpus = CorpusVersion.start_ingestion!(book: @book, source_filename: "wool.pdf", source_sha256: SecureRandom.hex(32))
    toc = (1..5).map { |n| ["Chapter #{n}", 11] }
    body = (1..5).map { |n| [n.to_s, 12_000] }
    offset = 0
    corpus.update!(content: "x" * (toc + body).sum { |_, chars| chars })
    (toc + body).each_with_index do |(title, chars), position|
      corpus.chapters.create!(position: position, title: title, kind: "chapter", start_char: offset, end_char: offset + chars)
      offset += chars
    end

    get pipeline_path
    assert_select ".pipeline-row .pipeline-status--failed", text: "Structure défaillante"

    get book_corpus_version_path(@book, corpus, step: "structure")
    assert_response :success
    assert_match "Structure défaillante", response.body
    assert_match "le sommaire du livre a probablement été découpé comme des chapitres", response.body
    assert_select "tr.table-danger", 6 # 5 entrées du sommaire + la numérotation qui repart
    assert_select "tr.table-danger .badge", text: "entrée du sommaire", count: 5
  end

  test "PDF déjà traité redéposé : aucun traitement et aucun fichier conservé" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    corpus = @book.corpus_versions.last
    assert_no_difference -> { ActiveStorage::Blob.count } do
      assert_no_enqueued_jobs { post book_corpus_versions_path(@book), params: { pdf: upload } }
    end
    assert_redirected_to book_corpus_version_path(@book, corpus)
    get book_corpus_version_path(@book, corpus, step: "pdf")
    assert_match "le PDF n'est gardé que le temps du traitement", response.body
  end

  test "corpus d'un pipeline antérieur : bannière, PDF redéposé, analyse en mode retraitement, lancement qui remplace le graphe" do
    corpus = sealed_corpus!(@book, sha: Digest::SHA256.file(tiny_pdf_path).hexdigest)

    get book_corpus_version_path(@book, corpus)
    assert_match "version antérieure du pipeline", response.body
    assert_select "a[href=?]", new_book_corpus_version_path(@book, reprocess: 1)

    get new_book_corpus_version_path(@book, reprocess: 1)
    assert_select "input[name=reprocess][value='1']"
    post book_corpus_versions_path(@book), params: { pdf: upload, reprocess: "1" }
    blob = ActiveStorage::Blob.order(:id).last
    assert_redirected_to preview_book_corpus_versions_path(@book, blob: blob.signed_id, reprocess: "1")

    get preview_book_corpus_versions_path(@book, blob: blob.signed_id, reprocess: 1)
    assert_response :success
    assert_match "nouvelle version du corpus", response.body
    assert_select "input[name=reprocess][value='1']"

    assert_enqueued_with(job: Roman::ProcessBookJob, args: [@book.id, blob.id, nil, "always", true]) do
      post launch_book_corpus_versions_path(@book), params: { blob: blob.signed_id, mode: "full", reprocess: "1" }
    end
  end

  test "retour arrière vers l'analyse pendant un retraitement : renvoi au suivi, pas de second lancement payant" do
    sealed_corpus!(@book, sha: Digest::SHA256.file(tiny_pdf_path).hexdigest) # version d'un pipeline antérieur
    fresh = Roman::Ingestion::Importer.call(book: @book, pdf_path: tiny_pdf_path, reprocess: true) # en cours
    blob = ActiveStorage::Blob.create_and_upload!(io: File.open(tiny_pdf_path), filename: "tour.pdf")

    get preview_book_corpus_versions_path(@book, blob: blob.signed_id, reprocess: 1)
    assert_redirected_to book_corpus_version_path(@book, fresh)
    assert_no_enqueued_jobs do
      post launch_book_corpus_versions_path(@book), params: { blob: blob.signed_id, mode: "full", reprocess: "1" }
    end
    assert_redirected_to book_corpus_version_path(@book, fresh)
    assert_match "déjà été traité (version #{fresh.version})", flash[:notice]
  end

  test "retour arrière vers l'analyse après le traitement : PDF supprimé, ni erreur ni lancement" do
    blob = ActiveStorage::Blob.create_and_upload!(io: File.open(tiny_pdf_path), filename: "tour.pdf")
    signed_id = blob.signed_id
    blob.purge # fin du traitement (Roman::ProcessBookJob)

    get preview_book_corpus_versions_path(@book, blob: signed_id, reprocess: 1)
    assert_redirected_to book_corpus_versions_path(@book)
    assert_match "n'est plus disponible", flash[:alert]
    assert_no_enqueued_jobs do
      post launch_book_corpus_versions_path(@book), params: { blob: signed_id, mode: "full", reprocess: "1" }
    end
    assert_redirected_to book_corpus_versions_path(@book)

    get preview_book_corpus_versions_path(@book, blob: "falsifié")
    assert_redirected_to book_corpus_versions_path(@book)
  end

  test "étape nettoyage : texte nettoyé conservé, sans comparaison (PDF non conservé)" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    corpus = @book.corpus_versions.last
    get book_corpus_version_path(@book, corpus, step: "nettoyage")
    assert_match "PDF source n'est pas conservé", response.body
    assert_match "Phileas", response.body
    get book_corpus_version_path(@book, corpus)
    assert_no_match "version antérieure du pipeline", response.body
  end

  test "reprise d'un traitement inachevé (essai partiel)" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path, extraction_limit: 1)
    corpus = @book.corpus_versions.last
    assert Roman::CorpusReport.new(corpus).steps.find { |s| s.key == "graphe" }.status != :done

    assert_enqueued_with(job: Roman::ResumeCorpusJob, args: [corpus.id, nil]) do
      post resume_book_corpus_version_path(@book, corpus)
    end
    # Reprise SANS le PDF : les étapes manquantes sont faites à partir de la base
    perform_enqueued_jobs
    assert_equal "finalized", corpus.graph_versions.last.reload.status
    assert_equal "active", corpus.graph_versions.last.activation_state
  end

  test "texte jamais extrait : pas de reprise possible, il faut réimporter le PDF" do
    corpus = CorpusVersion.start_ingestion!(book: @book, source_filename: "tour.pdf", source_sha256: "a" * 64)
    corpus.update!(status: "failed", error_message: "PDF illisible")
    assert_no_enqueued_jobs { post resume_book_corpus_version_path(@book, corpus) }
    assert_redirected_to book_corpus_version_path(@book, corpus)
    assert_match "réimporte le PDF", flash[:alert]
  end

  test "un livre d'un autre utilisateur est introuvable" do
    other = roman_book!
    get new_book_corpus_version_path(other)
    assert_response :not_found
  end
end
