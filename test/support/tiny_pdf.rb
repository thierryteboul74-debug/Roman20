# Génère un petit PDF texte (sans dépendance) pour tester l'import sans le roman pilote complet.
module TinyPdf
  module_function

  # pages : tableau de pages, chaque page étant un tableau de lignes (UTF-8).
  # images : images intégrées à la PREMIÈRE page, chacune { data:, width:, height:, filter:, color_space: }
  #          (ex. filter: "DCTDecode" pour un JPEG, color_space: "DeviceRGB").
  # outline : signets du PDF, chacun { title:, page:, children: [...], action: true (destination via /A GoTo) }.
  def write(path, pages, images: [], outline: [])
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
    add_outline(objects, kids, outline) if outline.any?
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

  def add_outline(objects, kids, items)
    objects << nil
    root = objects.size
    top = outline_items(objects, kids, items, root)
    objects[root - 1] = "<< /Type /Outlines /First #{top.first} 0 R /Last #{top.last} 0 R /Count #{top.size} >>"
    objects[0] = "<< /Type /Catalog /Pages 2 0 R /Outlines #{root} 0 R >>"
  end

  def outline_items(objects, kids, items, parent)
    numbers = items.map { objects << nil; objects.size }
    items.each_with_index do |item, i|
      children = Array(item[:children]).any? ? outline_items(objects, kids, item[:children], numbers[i]) : []
      target = "[#{kids.fetch(item[:page] - 1)} 0 R /Fit]"
      parts = ["/Title <#{("\uFEFF" + item[:title]).encode('UTF-16BE').unpack1('H*').upcase}>", "/Parent #{parent} 0 R",
               item[:action] ? "/A << /S /GoTo /D #{target} >>" : "/Dest #{target}"]
      parts << "/Prev #{numbers[i - 1]} 0 R" if i.positive?
      parts << "/Next #{numbers[i + 1]} 0 R" if i < numbers.size - 1
      parts << "/First #{children.first} 0 R /Last #{children.last} 0 R /Count #{children.size}" if children.any?
      objects[numbers[i] - 1] = "<< #{parts.join(' ')} >>"
    end
    numbers
  end

  def escape(line)
    line.encode("Windows-1252").b.gsub(/([\\()])/n) { "\\#{Regexp.last_match(1)}" }
  end
end
