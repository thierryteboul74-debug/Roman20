# Génère un petit PDF texte (sans dépendance) pour tester l'import sans le roman pilote complet.
module TinyPdf
  module_function

  # pages : tableau de pages, chaque page étant un tableau de lignes (UTF-8).
  def write(path, pages)
    objects = ["<< /Type /Catalog /Pages 2 0 R >>", nil,
               "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"]
    kids = pages.map do |lines|
      body = "BT /F1 11 Tf 14 TL 50 780 Td\n" +
             lines.map { |l| "(#{escape(l)}) '\n" }.join + "ET"
      objects << "<< /Length #{body.bytesize} >>\nstream\n#{body}\nendstream"
      content = objects.size
      objects << "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents #{content} 0 R >>"
      objects.size
    end
    objects[1] = "<< /Type /Pages /Kids [#{kids.map { |k| "#{k} 0 R" }.join(' ')}] /Count #{kids.size} >>"
    pdf = "%PDF-1.4\n".b
    offsets = objects.each_with_index.map do |obj, i|
      offset = pdf.bytesize
      pdf << "#{i + 1} 0 obj\n".b << obj.b << "\nendobj\n".b
      offset
    end
    xref = pdf.bytesize
    pdf << "xref\n0 #{objects.size + 1}\n0000000000 65535 f \n".b
    offsets.each { |o| pdf << format("%010d 00000 n \n", o).b }
    pdf << "trailer\n<< /Size #{objects.size + 1} /Root 1 0 R >>\nstartxref\n#{xref}\n%%EOF\n".b
    File.binwrite(path, pdf)
    path
  end

  def escape(line)
    line.encode("Windows-1252").b.gsub(/([\\()])/n) { "\\#{Regexp.last_match(1)}" }
  end
end
