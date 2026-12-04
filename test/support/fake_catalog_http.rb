# Sécurité des tests : AUCUN appel réseau réel vers les sources bibliographiques (Open Library).
Roman::Catalog::Http.prepend(Module.new do
  def get(*, **) = raise("appel HTTP réel interdit pendant les tests")
end)

# Faux accès HTTP : réponses JSON et images préparées par URL (préfixe), requêtes enregistrées.
class FakeCatalogHttp
  attr_reader :requests

  def initialize
    @routes = []
    @requests = []
  end

  def json(prefix, payload) = tap { @routes << [prefix, :json, payload] }

  def image(prefix, width:, height:, content_type: "image/jpeg", status: 200)
    tap { @routes << [prefix, :image, { width: width, height: height, content_type: content_type, status: status }] }
  end

  def get_json(url)
    @requests << url
    _, kind, payload = route(url)
    raise Roman::Catalog::Http::Error, "pas de JSON pour #{url}" unless kind.nil? || kind == :json

    payload && JSON.parse(payload.to_json)
  end

  def get(url)
    @requests << url
    _, kind, spec = route(url)
    unless kind == :image
      return Roman::Catalog::Http::Response.new(status: 404, content_type: "text/html", body: "",
                                                final_url: url)
    end

    Roman::Catalog::Http::Response.new(status: spec[:status], content_type: spec[:content_type],
                                       body: FakeCatalogHttp.jpeg(spec[:width], spec[:height]), final_url: url)
  end

  # En-tête JPEG minimal (SOI + SOF0) suivi d'octets de remplissage (« image » non vide).
  def self.jpeg(width, height)
    header = "\xFF\xD8\xFF\xC0\x00\x11\x08".b + [height, width].pack("nn") + "\x03\x01\x22\x00".b
    header + ("\x7F".b * (width * height / 10))
  end

  private

  def route(url) = @routes.reverse.find { |prefix, _, _| url.start_with?(prefix) }
end
