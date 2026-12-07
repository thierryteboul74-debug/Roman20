require "pdf-reader"

module RomanPipeline
  # Sommaire intégré au PDF (signets) : titre, page de destination et profondeur de chaque entrée, dans l'ordre.
  # Source de structure la plus fiable quand elle existe : elle ne dépend pas du texte extrait (Prime Time n'a
  # aucun titre de chapitre dans son texte). Toute erreur de lecture donne un sommaire vide : le découpage
  # retombe alors sur les heuristiques de StructureParser.
  class PdfOutline
    VERSION = "pdf-outline/1"
    MAX_ENTRIES = 3_000

    Entry = Struct.new(:title, :page, :depth, :children, keyword_init: true)

    def self.read(pdf_path)
      new(PDF::Reader.new(pdf_path)).entries
    rescue StandardError
      []
    end

    def initialize(reader)
      @objects = reader.objects
      @page_numbers = @objects.page_references.each_with_index.to_h { |ref, i| [reference_key(ref), i + 1] }
    end

    def entries
      root = deref(@objects.trailer[:Root])
      outlines = deref(root&.dig(:Outlines))
      return [] unless outlines.is_a?(Hash) && outlines[:First]

      @root = root
      @visited = Set.new
      result = []
      walk(outlines[:First], 0, result)
      result
    end

    private

    def walk(node_ref, depth, result)
      while node_ref && result.size < MAX_ENTRIES
        key = node_ref.is_a?(PDF::Reader::Reference) ? reference_key(node_ref) : node_ref.object_id
        break unless @visited.add?(key)

        node = deref(node_ref)
        break unless node.is_a?(Hash)

        entry = Entry.new(title: decode(deref(node[:Title])), page: destination_page(node), depth: depth, children: 0)
        result << entry
        if node[:First]
          before = result.size
          walk(node[:First], depth + 1, result)
          entry.children = result[before..].count { |e| e.depth == depth + 1 }
        end
        node_ref = node[:Next]
      end
    end

    def destination_page(node)
      destination = deref(node[:Dest])
      if destination.nil? && (action = deref(node[:A])).is_a?(Hash)
        destination = deref(action[:D])
      end
      destination = named_destination(destination) if destination.is_a?(String) || destination.is_a?(Symbol)
      destination = deref(destination[:D]) if destination.is_a?(Hash)
      return unless destination.is_a?(Array) && destination.first

      page = destination.first
      page.is_a?(PDF::Reader::Reference) ? @page_numbers[reference_key(page)] : (page.to_i + 1 if page.is_a?(Integer))
    end

    # Destination nommée : dictionnaire /Dests (PDF 1.1) ou arbre de noms /Names /Dests.
    def named_destination(name)
      dests = deref(@root[:Dests])
      found = deref(dests[name.to_sym] || dests[name.to_s]) if dests.is_a?(Hash)
      return found if found

      names = deref(@root[:Names])
      tree = names.is_a?(Hash) ? deref(names[:Dests]) : nil
      tree ? lookup_name_tree(tree, name.to_s, 0) : nil
    end

    def lookup_name_tree(node, name, depth)
      return if depth > 20 || !node.is_a?(Hash)

      Array(deref(node[:Names])).each_slice(2) do |key, value|
        return deref(value) if decode(deref(key)) == name
      end
      Array(deref(node[:Kids])).each do |kid|
        found = lookup_name_tree(deref(kid), name, depth + 1)
        return found if found
      end
      nil
    end

    # Titre en UTF-16 (avec BOM) ou en PDFDocEncoding (proche de Latin-1).
    def decode(value)
      text = value.to_s.dup.force_encoding(Encoding::BINARY)
      decoded = if text.start_with?("\xFE\xFF".b)
                  text.byteslice(2..).force_encoding(Encoding::UTF_16BE)
                      .encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
                elsif text.dup.force_encoding(Encoding::UTF_8).valid_encoding?
                  text.force_encoding(Encoding::UTF_8)
                else
                  text.force_encoding(Encoding::ISO_8859_1).encode(Encoding::UTF_8)
                end
      decoded.delete("\u0000").gsub(/\s+/, " ").strip
    end

    def deref(value) = @objects.deref(value)

    def reference_key(ref) = [ref.id, ref.gen]
  end
end
