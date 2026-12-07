# « Le récit » (stories/show) : mise en forme des résumés produits par le pipeline, pour donner envie de lire.
# Le texte n'est jamais réécrit : il est seulement découpé (chapeau, paragraphes, intertitres) et les personnages
# du résumé sont mis en valeur à leur première mention. Aucun appel IA.
module StoriesHelper
  SENTENCE_BREAK = /(?<=[.!?…»])\s+(?=[[:upper:]«"“])/
  # « Dénouement : … » en début d'un bloc qui n'est pas le premier : un intertitre (trois mots au plus)
  HEADING = /\A(?<title>[[:alpha:]’' -]{3,40}?)\s*:\s+(?<rest>.+)\z/m
  SENTENCES_PER_PARAGRAPH = 3

  # Première phrase isolée (story-prose__lead, sans style particulier), puis paragraphes de quelques phrases ;
  # un bloc « Libellé : texte » reçoit un intertitre.
  def story_prose(text, names: [])
    marker = name_marker(names)
    first = true
    parts = text.to_s.strip.split(/\n\s*\n/).flat_map do |block|
      block = block.squish
      heading = block.match(HEADING) unless first # le premier bloc ouvre le texte : pas d'intertitre
      heading = nil if heading && heading[:title].split.size > 3
      block = heading[:rest] if heading
      sentences = block.split(SENTENCE_BREAK)
      paragraphs = []
      paragraphs << tag.p(marker.call(sentences.shift), class: "story-prose__lead") if first && sentences.any?
      first = false
      sentences.each_slice(SENTENCES_PER_PARAGRAPH) { |group| paragraphs << tag.p(marker.call(group.join(" "))) }
      [(tag.h3(heading[:title].strip, class: "story-prose__heading") if heading), *paragraphs].compact
    end
    tag.div(safe_join(parts), class: "story-prose")
  end

  # Noms des personnages d'un résumé : chaînes (chapitres) ou fiches { name, role, evolution } (synopsis)
  def story_character_names(summary)
    Array(summary.structured&.dig("characters")).map { |character| character.is_a?(Hash) ? character["name"] : character }
                                               .compact_blank.uniq
  end

  private

  # Échappe le texte, puis met en valeur la première mention de chaque nom (les plus longs d'abord :
  # « Hari Seldon » avant « Seldon »)
  def name_marker(names)
    seen = Set.new
    patterns = names.compact_blank.uniq.sort_by { |name| -name.length }
                    .map { |name| [name, /(?<![[:alnum:]])#{Regexp.escape(ERB::Util.html_escape(name))}(?![[:alnum:]])/] }
    lambda do |text|
      html = ERB::Util.html_escape(text).to_str
      patterns.each do |name, pattern|
        next if seen.include?(name)
        next unless html.match?(pattern)

        html = html.sub(pattern) { |match| "<strong class=\"story-prose__name\">#{match}</strong>" }
        seen << name
        # « Seldon » est déjà mis en valeur avec « Hari Seldon »
        patterns.each { |other, _| seen << other if name.include?(other) }
      end
      html.html_safe # rubocop:disable Rails/OutputSafety -- texte échappé ci-dessus, seules nos balises <strong> s'y ajoutent
    end
  end
end
