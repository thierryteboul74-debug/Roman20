require "securerandom"
require_relative "structure_parser" unless defined?(Rails)

module RomanPipeline
  # RomanPipeline::Chunker
  #
  # Découpage hiérarchique Macro -> Meso -> Micro pour Roman 2.0.
  #
  # Règles de dimensionnement (en tokens) :
  # - Macro : Min 1500, Target 2100, Max 2600
  # - Meso  : Min 700,  Target 850,  Max 1100
  # - Micro : Min 250,  Target 350,  Max 450
  #
  # Priorités de segmentation :
  # 1. Frontières des sections et chapitres.
  # 2. Frontières naturelles entre paragraphes.
  # 3. À défaut, frontières entre phrases complètes.
  # 4. Ne jamais couper une phrase en son milieu.
  # 5. Pas d'overlap artificiel entre chunks (hiérarchie stricte).
  # 6. Maintien strict de la géolocalisation (char_start, char_end, page_start, page_end, char_count, token_count).
  # build_document consumes the canonical text and emits global UTF-8 byte offsets.
  class Chunker
    VERSION = "hierarchical-sentence/3"
    # Paramètres par niveau (tokens)
    attr_reader :macro_min, :macro_target, :macro_max
    attr_reader :meso_min,  :meso_target,  :meso_max
    attr_reader :micro_min, :micro_target, :micro_max

    def initialize(
      macro_min: nil, macro_target: nil, macro_max: nil,
      meso_min: nil,  meso_target: nil,  meso_max: nil,
      micro_min: nil, micro_target: nil, micro_max: nil,
      # Compatibilité avec anciens noms de paramètres
      macro_size: nil, meso_size: nil, micro_size: nil, overlap: nil
    )
      # 1. MACRO : Séquence narrative
      @macro_min    = (macro_min || ENV["MACRO_MIN"] || 1500).to_i
      @macro_target = (macro_target || macro_size || ENV["MACRO_TARGET"] || 2100).to_i
      @macro_max    = (macro_max || ENV["MACRO_MAX"] || 2600).to_i

      # 2. MESO : Unité narrative ou thématique
      @meso_min     = (meso_min || ENV["MESO_MIN"] || 700).to_i
      @meso_target  = (meso_target || meso_size || ENV["MESO_TARGET"] || 850).to_i
      @meso_max     = (meso_max || ENV["MESO_MAX"] || 1100).to_i

      # 3. MICRO : Unité de retrieval
      @micro_min    = (micro_min || ENV["MICRO_MIN"] || 250).to_i
      @micro_target = (micro_target || micro_size || ENV["MICRO_TARGET"] || 350).to_i
      @micro_max    = (micro_max || ENV["MICRO_MAX"] || 450).to_i
    end

    # Découpe une liste de sections (chapitres) en chunks Macro, Meso et Micro
    def build(sections)
      build_chunks(sections)
    end

    def build_document(cleaned_text, pages:, sections: nil)
      unless cleaned_text.encoding == Encoding::UTF_8 && cleaned_text.valid_encoding?
        raise EncodingError, "Le texte canonique doit être un UTF-8 valide"
      end
      byte_offsets = char_to_byte_offsets(cleaned_text)
      sections ||= StructureParser.parse_document(cleaned_text, pages)

      build_chunks(
        sections,
        source_text: cleaned_text,
        page_ranges: pages,
        byte_offsets: byte_offsets
      )
    end

    # Méthode standardisée de comptage des tokens pour Roman 2.0.
    # Conçue pour être proche des tokenizers WordPiece / BPE multilingues
    # (nomic-embed-text, cl100k, BERT multilingual).
    def count_tokens(text)
      return 0 if text.nil? || text.empty?

      # Découpage en mots/tokens élémentaires et ponctuation
      # Pour le français et les alphabets latins, les mots longs et la ponctuation
      # génèrent des sous-tokens (subwords).
      words_and_punct = text.scan(/[\p{L}\d]+|[^\s\p{L}\d]/)
      estimated_tokens = 0

      words_and_punct.each do |token|
        len = token.length
        if len <= 4
          estimated_tokens += 1
        elsif len <= 8
          estimated_tokens += 2
        elsif len <= 12
          estimated_tokens += 3
        else
          estimated_tokens += (len / 4.0).ceil
        end
      end

      [estimated_tokens, 1].max
    end

    private

    def build_chunks(sections, source_text: nil, page_ranges: nil, byte_offsets: nil)
      all_chunks = []

      sections.each do |section|
        next if section[:kind] == :part && section[:has_body] == false
        # Paratexte d'édition (page de titre, table des matières, notice de l'éditeur) : pas du texte de l'œuvre.
        next if section[:paratext]

        text = section[:text].to_s
        next if text.strip.empty?

        offset_context = if source_text
          {
            source_text: source_text,
            section_start_char: section.fetch(:canonical_start_char),
            byte_offsets: byte_offsets,
            page_ranges: page_ranges
          }
        end

        page_map = if offset_context
          build_document_page_map(section, page_ranges)
        else
          build_page_map(section)
        end

        # 2. Structurer la section en unités atomiques (phrases et paragraphes)
        # Chaque phrase possède ses coordonnées absolues dans text et sa pagination exacte.
        sentences = parse_sentences(text, page_map, offset_context)
        next if sentences.empty?

        section_title = section[:title]

        # 3. Découpage MACRO (par paragraphes puis phrases, sans chevauchement)
        macro_chunks = create_macro_chunks(sentences, section_title, text, offset_context)

        macro_chunks.each do |macro|
          all_chunks << macro

          # Récupération des phrases appartenant à ce chunk macro
          macro_sentences = sentences[macro[:sent_start_rel]...macro[:sent_end_rel]]
          next if macro_sentences.nil? || macro_sentences.empty?

          # 4. Découpage MESO au sein du Macro parent
          meso_chunks = create_meso_chunks(macro_sentences, macro[:id], section_title, text, offset_context)

          meso_chunks.each do |meso|
            all_chunks << meso

            # Récupération des phrases appartenant à ce chunk meso
            meso_sentences = macro_sentences[meso[:sent_start_rel]...meso[:sent_end_rel]]
            next if meso_sentences.nil? || meso_sentences.empty?

            # 5. Découpage MICRO au sein du Meso parent (avec ancêtre Macro)
            micro_chunks = create_micro_chunks(meso_sentences, meso[:id], macro[:id], section_title, text, offset_context)
            all_chunks.concat(micro_chunks)
          end
        end
      end

      # 6. Établissement des liaisons séquentielles ordonnées entre micro-chunks
      add_neighbor_links(all_chunks)

      all_chunks
    end

    # Construit la table d'intervalles de caractères pour la pagination
    def build_page_map(section)
      ranges = []
      current_offset = 0

      if section[:pages_content] && section[:pages_content].any?
        section[:pages_content].each do |item|
          len = item[:text].length
          ranges << {
            page: item[:page],
            char_start: current_offset,
            char_end: current_offset + len
          }
          current_offset += len
        end
      else
        ranges << {
          page: section[:page_start] || 1,
          char_start: 0,
          char_end: section[:text].length
        }
      end

      ranges
    end

    def build_document_page_map(section, page_ranges)
      section_start = section.fetch(:canonical_start_char)
      section_end = section.fetch(:canonical_end_char)

      page_ranges.filter_map do |page|
        start_char = [section_start, page[:cleaned_start_char]].max
        end_char = [section_end, page[:cleaned_end_char]].min
        next unless start_char < end_char

        {
          page: page[:page],
          char_start: start_char - section_start,
          char_end: end_char - section_start
        }
      end
    end

    # Résout le numéro de page précis à partir d'un offset dans le texte
    def page_for_offset(offset, page_map)
      found = page_map.find { |range| offset >= range[:char_start] && offset < range[:char_end] }
      found ? found[:page] : page_map.last[:page]
    end

    # Découpe le texte en conservant les frontières de paragraphes (\n\n) et de phrases.
    # Attache à chaque phrase ses indices de caractère exacts dans le texte source
    # ainsi que ses pages réelles.
    def parse_sentences(text, page_map, offset_context)
      sentences = []
      paragraph_index = 0

      paragraph_ranges(text).each do |paragraph_range|
        para_start = paragraph_range[:start]
        para_end = paragraph_range[:end]
        para_clean = text[para_start...para_end].strip

        # Découpage du paragraphe en phrases complètes
        # Regex : coupe après ponctuation (. ? ! … » " ”) suivie d'un espace ou fin de ligne
        # Ne casse jamais l'intérieur d'un mot ni une abréviation sans espace.
        sent_parts = para_clean.split(/(?<=[.!?…»”"])\s+(?![»”"])(?!\p{Ll})/)
        para_cursor = para_start

        sent_parts.each_with_index do |s_text, s_in_para_idx|
          sent_clean = s_text.strip
          next if sent_clean.empty?

          s_start = text.index(sent_clean, para_cursor) || para_cursor
          s_end   = s_start + sent_clean.length
          para_cursor = s_end

          p_start = page_for_offset(s_start, page_map)
          p_end   = page_for_offset(s_end - 1, page_map)

          # Indique si cette phrase termine un paragraphe naturel
          is_para_end = (s_in_para_idx == sent_parts.length - 1)

          sentence = {
            text: sent_clean,
            char_start: s_start,
            char_end: s_end,
            page_start: p_start,
            page_end: p_end,
            paragraph_index: paragraph_index,
            is_para_end: is_para_end,
            token_count: count_tokens(sent_clean)
          }
          if offset_context
            global_start_char = offset_context[:section_start_char] + s_start
            global_end_char = offset_context[:section_start_char] + s_end
            sentence[:start_offset] = offset_context[:byte_offsets].fetch(global_start_char)
            sentence[:end_offset] = offset_context[:byte_offsets].fetch(global_end_char)
          end
          sentences << sentence
        end

        paragraph_index += 1
      end

      sentences
    end

    def paragraph_ranges(text)
      ranges = []
      cursor = 0

      text.split(/\n{2,}/, -1).each do |paragraph|
        content = paragraph.strip
        next if content.empty?

        start_char = text.index(content, cursor) || cursor
        end_char = start_char + content.length
        cursor = end_char
        previous_range = ranges.last

        if previous_range && continuation_fragment?(
          text[previous_range[:start]...previous_range[:end]],
          content
        )
          previous_range[:end] = end_char
        else
          ranges << { start: start_char, end: end_char }
        end
      end

      ranges
    end

    def continuation_fragment?(previous, following)
      previous = previous.rstrip
      following = following.lstrip
      return false if previous.empty? || following.empty?
      return false if previous.match?(/[.!?…»”"')\]]\z/)

      following.match?(/\A\p{Ll}/)
    end

    # =========================================================================
    # ALGORITHME DE REGROUPEMENT HIÉRARCHIQUE
    # Privilégie les fins de paragraphes, puis les fins de phrases.
    # =========================================================================

    def create_macro_chunks(sentences, section_title, full_text, offset_context)
      slices = partition_sentences(
        sentences,
        min_tokens: @macro_min,
        target_tokens: @macro_target,
        max_tokens: @macro_max
      )

      slices.map do |slice|
        first_sent = sentences[slice[:start_idx]]
        last_sent  = sentences[slice[:end_idx] - 1]

        c_start = first_sent[:char_start]
        c_end   = last_sent[:char_end]
        coordinates = chunk_coordinates(full_text, first_sent, last_sent, offset_context)

        coordinates.merge(
          id: SecureRandom.uuid,
          level: "macro",
          char_count: coordinates[:text].length,
          token_count: slice[:token_count],
          parent_id: nil,
          chapter_title: section_title,
          **page_metadata(first_sent, last_sent, offset_context, coordinates),
          sent_start_rel: slice[:start_idx],
          sent_end_rel: slice[:end_idx]
        )
      end
    end

    def create_meso_chunks(sentences, macro_id, section_title, full_text, offset_context)
      slices = partition_sentences(
        sentences,
        min_tokens: @meso_min,
        target_tokens: @meso_target,
        max_tokens: @meso_max
      )

      slices.map do |slice|
        first_sent = sentences[slice[:start_idx]]
        last_sent  = sentences[slice[:end_idx] - 1]

        c_start = first_sent[:char_start]
        c_end   = last_sent[:char_end]
        coordinates = chunk_coordinates(full_text, first_sent, last_sent, offset_context)

        coordinates.merge(
          id: SecureRandom.uuid,
          level: "meso",
          char_count: coordinates[:text].length,
          token_count: slice[:token_count],
          parent_id: macro_id,
          chapter_title: section_title,
          **page_metadata(first_sent, last_sent, offset_context, coordinates),
          sent_start_rel: slice[:start_idx],
          sent_end_rel: slice[:end_idx]
        )
      end
    end

    def create_micro_chunks(sentences, meso_id, macro_id, section_title, full_text, offset_context)
      slices = partition_sentences(
        sentences,
        min_tokens: @micro_min,
        target_tokens: @micro_target,
        max_tokens: @micro_max
      )

      slices.map do |slice|
        first_sent = sentences[slice[:start_idx]]
        last_sent  = sentences[slice[:end_idx] - 1]

        c_start = first_sent[:char_start]
        c_end   = last_sent[:char_end]
        coordinates = chunk_coordinates(full_text, first_sent, last_sent, offset_context)

        coordinates.merge(
          id: SecureRandom.uuid,
          level: "micro",
          char_count: coordinates[:text].length,
          token_count: slice[:token_count],
          parent_id: meso_id,
          ancestor_id: macro_id,
          chapter_title: section_title,
          **page_metadata(first_sent, last_sent, offset_context, coordinates)
        )
      end
    end

    def chunk_coordinates(full_text, first_sentence, last_sentence, offset_context)
      char_start = first_sentence[:char_start]
      char_end = last_sentence[:char_end]

      if offset_context
        start_offset = first_sentence.fetch(:start_offset)
        end_offset = last_sentence.fetch(:end_offset)
        global_start_char = offset_context[:section_start_char] + char_start
        global_end_char = offset_context[:section_start_char] + char_end
        unless start_offset.is_a?(Integer) && end_offset.is_a?(Integer) && start_offset < end_offset
          raise ArgumentError, "Plage de chunk invalide"
        end
        unless utf8_byte_boundary?(offset_context[:source_text], start_offset) &&
            utf8_byte_boundary?(offset_context[:source_text], end_offset)
          raise ArgumentError, "Offset de chunk au milieu d'un caractère UTF-8"
        end
        source_text = offset_context[:source_text].byteslice(start_offset, end_offset - start_offset)
        section_text = full_text[char_start...char_end]
        raise "Chunk différent de sa source canonique" unless source_text == section_text

        {
          text: source_text,
          start_offset: start_offset,
          end_offset: end_offset,
          offset_unit: :utf8_bytes,
          char_start: global_start_char,
          char_end: global_end_char,
          section_char_start: char_start,
          section_char_end: char_end
        }
      else
        text = full_text[char_start...char_end].strip
        {
          text: text,
          char_start: char_start,
          char_end: char_end
        }
      end
    end

    def utf8_byte_boundary?(text, offset)
      return false unless offset.is_a?(Integer) && offset >= 0 && offset <= text.bytesize
      return true if offset.zero? || offset == text.bytesize

      (text.getbyte(offset) & 0b1100_0000) != 0b1000_0000
    end

    def char_to_byte_offsets(text)
      offsets = [0]
      text.each_char { |character| offsets << offsets.last + character.bytesize }
      offsets.freeze
    end

    def page_metadata(first_sentence, last_sentence, offset_context, coordinates)
      if offset_context
        source_pages = offset_context[:page_ranges].filter_map do |page|
          if coordinates[:start_offset] < page[:cleaned_end_offset] &&
              coordinates[:end_offset] > page[:cleaned_start_offset]
            page[:page]
          end
        end
        raise "Chunk sans page source" if source_pages.empty?

        {
          start_page: source_pages.first,
          end_page: source_pages.last,
          source_pages: source_pages
        }
      else
        {
          page_start: first_sentence[:page_start],
          page_end: last_sentence[:page_end]
        }
      end
    end

    # Découpe une liste de phrases consécutives en tranches optimales :
    # 1. Cherche en priorité une fin de paragraphe naturelle proche de `target_tokens`
    #    qui reste <= `max_tokens`.
    # 2. Si aucune fin de paragraphe n'est accessible entre min et max, cherche une fin de phrase
    #    proche de target_tokens sans dépasser max_tokens.
    # 3. Si une seule phrase dépasse déjà max_tokens, elle forme son propre chunk indivisible.
    # 4. En fin de séquence, accepte le reliquat même s'il est inférieur à min_tokens.
    def partition_sentences(sentences, min_tokens:, target_tokens:, max_tokens:)
      slices = []
      n = sentences.length
      i = 0

      while i < n
        # Cas d'une phrase isolée déjà géante
        if sentences[i][:token_count] >= max_tokens
          slices << {
            start_idx: i,
            end_idx: i + 1,
            token_count: sentences[i][:token_count]
          }
          i += 1
          next
        end

        # Explorer les candidats de fin [i ... j]
        accumulated_tokens = 0
        best_para_cut = nil
        best_sent_cut = nil
        j = i

        while j < n
          sent = sentences[j]
          next_token_count = accumulated_tokens + sent[:token_count]

          # Si l'ajout dépasse max_tokens et qu'on a déjà au moins une phrase, on s'arrête
          if next_token_count > max_tokens && j > i
            break
          end

          accumulated_tokens = next_token_count
          j += 1

          # Vérifier si j est une coupure acceptable
          if accumulated_tokens >= min_tokens
            if sent[:is_para_end]
              # Priorité 1 : coupure de paragraphe
              # On cherche celle qui s'approche le plus de target_tokens
              if best_para_cut.nil? || (accumulated_tokens - target_tokens).abs < (best_para_cut[:tokens] - target_tokens).abs
                best_para_cut = { end_idx: j, tokens: accumulated_tokens }
              end
            end

            # Priorité 2 : coupure de phrase
            if best_sent_cut.nil? || (accumulated_tokens - target_tokens).abs < (best_sent_cut[:tokens] - target_tokens).abs
              best_sent_cut = { end_idx: j, tokens: accumulated_tokens }
            end
          end

          # Si on a atteint ou dépassé la cible sur une fin de paragraphe, c'est optimal
          if sent[:is_para_end] && accumulated_tokens >= target_tokens
            best_para_cut = { end_idx: j, tokens: accumulated_tokens }
            break
          end
        end

        # Choix de la meilleure coupure
        chosen_cut = if best_para_cut
          best_para_cut
        elsif best_sent_cut
          best_sent_cut
        else
          # Reliquat de fin ou phrase indivisible
          { end_idx: j, tokens: accumulated_tokens }
        end

        slices << {
          start_idx: i,
          end_idx: chosen_cut[:end_idx],
          token_count: chosen_cut[:tokens]
        }

        i = chosen_cut[:end_idx]
      end

      slices
    end

    # Établit les liens previous / next entre Micro successifs
    def add_neighbor_links(chunks)
      micro_chunks = chunks.select { |c| c[:level] == "micro" }

      micro_chunks.each_with_index do |chunk, index|
        if index > 0
          chunk[:previous_chunk_id] = micro_chunks[index - 1][:id]
        end

        if index < micro_chunks.length - 1
          chunk[:next_chunk_id] = micro_chunks[index + 1][:id]
        end
      end
    end
  end
end
