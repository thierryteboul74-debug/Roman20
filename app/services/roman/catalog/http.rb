require "net/http"

# Roman 2.0 : accès HTTP en lecture seule aux sources bibliographiques publiques (Open Library).
# Délais courts, redirections limitées, taille des images plafonnée. Aucune donnée utilisateur n'est envoyée :
# seulement le titre et l'auteur recherchés.
module Roman
  module Catalog
    class Http
      class Error < StandardError; end

      Response = Struct.new(:status, :content_type, :body, :final_url, keyword_init: true)

      USER_AGENT = "Roman20-catalogue/1.0".freeze
      MAX_REDIRECTS = 5
      MAX_BYTES = 8 * 1024 * 1024
      OPEN_TIMEOUT = 5
      READ_TIMEOUT = 15

      # JSON d'une API ; nil si la ressource n'existe pas (404).
      def get_json(url)
        response = get(url)
        return nil if response.status == 404
        raise Error, "HTTP #{response.status} pour #{url}" unless response.status == 200

        JSON.parse(response.body)
      rescue JSON::ParserError => e
        raise Error, "réponse JSON invalide (#{url}) : #{e.message}"
      end

      # Réponse brute (suit les redirections) : utilisée pour vérifier une image de couverture.
      def get(url, redirects: MAX_REDIRECTS)
        uri = URI.parse(url)
        raise Error, "URL non HTTP : #{url}" unless uri.is_a?(URI::HTTP)

        Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                            open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
          request = Net::HTTP::Get.new(uri, "User-Agent" => USER_AGENT, "Accept" => "*/*")
          http.request(request) do |res|
            return res.is_a?(Net::HTTPRedirection) ? follow(res, uri, redirects) : read(res, uri)
          end
        end
      rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse, EOFError,
             URI::InvalidURIError => e
        raise Error, "#{e.class} : #{e.message} (#{url})"
      end

      private

      def follow(response, uri, redirects)
        raise Error, "trop de redirections (#{uri})" if redirects.zero?

        get(URI.join(uri.to_s, response["location"].to_s).to_s, redirects: redirects - 1)
      end

      def read(response, uri)
        body = +""
        response.read_body do |chunk|
          body << chunk
          raise Error, "réponse trop volumineuse (#{uri})" if body.bytesize > MAX_BYTES
        end
        Response.new(status: response.code.to_i, content_type: response["content-type"].to_s.split(";").first.to_s.strip,
                     body: body, final_url: uri.to_s)
      end
    end
  end
end
