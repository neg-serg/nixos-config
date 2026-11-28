{ mkBool, ... }:
{
  # Torrent stack (Transmission and related tools/services)
  options.features.torrent.enable = mkBool "enable Torrent stack (Transmission, tools, services)" true;
}
