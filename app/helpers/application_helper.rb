module ApplicationHelper
  # Roman 2.0 : adresse de partage adaptée à l'environnement actuel
def roman_share_url
  "#{request.base_url}/"
end

# Roman 2.0 : génération du QR code de partage au format SVG
def roman_share_qrcode
  qrcode = RQRCode::QRCode.new(roman_share_url, level: :m)

  qrcode.as_svg(
    color: "000000",
    fill: "ffffff",
    offset: 16,
    module_size: 4,
    standalone: false,
    use_path: true,
    viewbox: true
  ).html_safe
end
end
