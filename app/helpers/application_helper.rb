module ApplicationHelper
  # Roman 2.0 : adresse de partage adaptée à l'environnement actuel
def roman_share_url
  "#{roman_share_base_url}/"
end

# Roman 2.0 : génération du QR code de partage au format SVG
def roman_share_qrcode
  qrcode = RQRCode::QRCode.new(roman_share_url, level: :m)

  svg = qrcode.as_svg(
    color: "000000",
    fill: "ffffff",
    offset: 16,
    module_size: 4,
    standalone: true,
    use_path: true,
    viewbox: true
  )
  # On retire la ligne <?xml ... ?> : inutile au milieu d'une page HTML
  svg.sub(/\A<\?xml[^>]*\?>\s*/, "").html_safe
end
# Roman 2.0 : début de l'adresse de partage (http://hôte:port), sans le « / » final.
# En local, un téléphone ne comprend pas « localhost » : on met l'adresse du Mac sur le Wi-Fi à la place.
def roman_share_base_url
  return request.base_url unless Rails.env.development? && %w[localhost 127.0.0.1].include?(request.host)
  wifi_address = Socket.ip_address_list.find(&:ipv4_private?)
  return request.base_url unless wifi_address
  "#{request.protocol}#{wifi_address.ip_address}:#{request.port}"
end
end
