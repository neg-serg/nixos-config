{
  lib,
  config,
  pkgs,
  ...
}:
let
  guiEnabled = config.lib.neg.enabled "gui";

  # The proportional build (nerd-font-prop) is deliberately not installed: it
  # cost ~180 MiB for one GUI role, and the quasi set covers that role. The
  # browser and the launcher name "Iosevka Quasi" instead.
  # cost ~180 MiB for one GUI role. The browser and the launcher now name the
  # mono family instead.
  iosevkaNerd = pkgs.neg.iosevka-neg.nerd-font or pkgs.nerd-fonts.iosevka;
  # Quasi (QP) is the GUI face: patched with --single-width-glyphs, family
  # "Iosevka Quasi" (plus the "Iosevka Quasi Medium" alias Qt apps use).
  # empty share/fonts/truetype directory, so it resolves to nothing today.
  iosevkaNerdQuasi = pkgs.neg.iosevka-neg.nerd-font-quasi or iosevkaNerd;

  # Outfit ships only as a variable TTF in the Google Fonts repo, hence the
  # local package (same pattern as alkano-aio in the gui domain).
  outfit = pkgs.callPackage ./outfit.nix { };

  # Document fonts for WordCraft and Russian office files: GOST type A/B plus
  # ISOCPEUR, and Segoe UI for Word-like layout. Both are non-free (all rights
  # reserved), which the system-wide allowUnfree policy already permits.
  gost = pkgs.callPackage ./gost.nix { };
  segoe = pkgs.callPackage ./segoe.nix { };

  packages = [
    pkgs.pango # ensure fontconfig has Pango shaping libs for GTK
    iosevkaNerd # patched Iosevka Nerd Font for terminal/UI monospace
    iosevkaNerdQuasi # Iosevka Quasi (QP) for GUI readability
    outfit # Outfit geometric sans variable font (display/UI text)
    gost # Russian engineering fonts (GOST type A/B, ISOCPEUR)
    segoe # Segoe UI font family for Word-like documents
  ];
in
{
  config = lib.mkIf guiEnabled {
    fonts.packages = lib.mkAfter packages;
    fonts.fontconfig.defaultFonts = {
      serif = [ "Iosevka Quasi" ];
      sansSerif = [ "Iosevka Quasi" ];
      monospace = [ "Iosevka" ];
    };
  };
}
