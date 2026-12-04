# Génère un petit PDF texte (sans dépendance) pour tester l'import sans le roman pilote complet.
module TinyPdf
  module_function

  # pages : tableau de pages, chaque page étant un tableau de lignes (UTF-8).
  # images : images intégrées à la PREMIÈRE page, chacune { data:, width:, height:, filter:, color_space: }
  #          (ex. filter: "DCTDecode" pour un JPEG, color_space: "DeviceRGB").
  def write(path, pages, images: [])
    objects = ["<< /Type /Catalog /Pages 2 0 R >>", nil,
               "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"]
    xobjects = images.each_with_index.map do |img, i|
      objects << "<< /Type /XObject /Subtype /Image /Width #{img[:width]} /Height #{img[:height]} " \
                 "/ColorSpace /#{img.fetch(:color_space, 'DeviceRGB')} /BitsPerComponent 8 /Filter /#{img[:filter]} " \
                 "/Length #{img[:data].bytesize} >>\nstream\n".b + img[:data].b + "\nendstream".b
      "/Im#{i} #{objects.size} 0 R"
    end
    kids = pages.each_with_index.map do |lines, index|
      xobject = index.zero? && xobjects.any? ? " /XObject << #{xobjects.join(' ')} >>" : ""
      body = "BT /F1 11 Tf 14 TL 50 780 Td\n" +
             lines.map { |l| "(#{escape(l)}) '\n" }.join + "ET"
      objects << "<< /Length #{body.bytesize} >>\nstream\n#{body}\nendstream"
      content = objects.size
      objects << "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >>#{xobject} >> /Contents #{content} 0 R >>"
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
