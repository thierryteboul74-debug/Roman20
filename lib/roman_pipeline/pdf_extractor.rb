require "pdf-reader"

module RomanPipeline
  class PdfExtractor
    # /3 : regroupement des runs par proximité verticale (évite de couper un mot ou un nombre sur sa propre ligne
    # lors d'un micro-décalage vertical < 1 pt).
    VERSION = "pdf-reader-positioned-lines/3"

    def self.extract(pdf_path)
      reader = PDF::Reader.new(pdf_path)
      reader.pages.each_with_index.map do |page, index|
        {
          page: index + 1,
          text: extract_page_text(page)
        }
      end
    end

    def self.extract_page_text(page)
      lines = group_runs_by_line(page.runs).map do |runs|
        ordered_runs = runs.sort_by(&:x)
        {
          y: median(ordered_runs.map(&:y)),
          x: ordered_runs.first.x,
          font_size: median(ordered_runs.map(&:font_size)),
          text: render_line(ordered_runs)
        }
      end
      return "" if lines.empty?

      baseline_x = lines.map { |line| line[:x].round }.tally.max_by { |x, count| [count, -x] }.first
      font_size = median(lines.map { |line| line[:font_size] }) || 12
      line_spacing = median(lines.each_cons(2).map { |previous, current| previous[:y] - current[:y] }.select(&:positive?)) ||
                     (font_size * 1.2)

      lines.each_with_index.map do |line, index|
        indent = line[:x] - baseline_x >= font_size * 0.6
        paragraph_break = if index.zero?
          false
        else
          previous = lines[index - 1]
          vertical_gap = previous[:y] - line[:y]
          vertical_gap >= line_spacing * 1.5 || indent
        end
        separator = index.zero? ? "" : (paragraph_break ? "\n\n" : "\n")
        indentation = indent ? "  " : ""
        "#{separator}#{indentation}#{line[:text]}"
      end.join
    end

    def self.group_runs_by_line(runs)
      return [] if runs.empty?

      sorted = runs.sort_by { |run| [-run.y, run.x] }
      font_size = median(sorted.map(&:font_size)) || 12.0
      tolerance = (font_size.to_f * 0.2).clamp(0.5, 2.0)

      lines = []
      current_line = [sorted.first]
      current_y = sorted.first.y

      sorted.drop(1).each do |run|
        if (current_y - run.y).abs <= tolerance
          current_line << run
        else
          lines << current_line
          current_line = [run]
          current_y = run.y
        end
      end
      lines << current_line
      lines
    end
    private_class_method :group_runs_by_line

    def self.render_line(runs)
      runs.each_with_index.map do |run, index|
        previous = runs[index - 1] if index.positive?
        gap = previous ? run.x - previous.endx : 0
        separator = if previous && gap >= run.font_size * 0.2 &&
            !previous.text.match?(/[ \t\u00A0]\z/) &&
            !run.text.match?(/\A[ \t\u00A0]/)
          " "
        else
          ""
        end
        "#{separator}#{run.text}"
      end.join
    end
    private_class_method :render_line

    def self.median(values)
      sorted = values.compact.sort
      return if sorted.empty?

      sorted[(sorted.length - 1) / 2]
    end
    private_class_method :median
  end
end
