require "pdf-reader"

module RomanPipeline
  class PdfExtractor
    VERSION = "pdf-reader-positioned-lines/2"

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
      lines = page.runs.group_by { |run| run.y.to_i }.map do |y, runs|
        ordered_runs = runs.sort_by(&:x)
        {
          y: y,
          x: ordered_runs.first.x,
          font_size: median(ordered_runs.map(&:font_size)),
          text: render_line(ordered_runs)
        }
      end.sort_by { |line| -line[:y] }
      return "" if lines.empty?

      baseline_x = lines.map { |line| line[:x].round }.tally.max_by { |x, count| [count, -x] }.first
      font_size = median(lines.map { |line| line[:font_size] }) || 12
      line_spacing = median(lines.each_cons(2).map { |previous, current| previous[:y] - current[:y] }.select(&:positive?))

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
