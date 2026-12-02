{
  stdenvNoCC,
  fetchurl,
  lib,
  hyprcursor,
  xcur2png,
}:
stdenvNoCC.mkDerivation rec {
  pname = "Alkano-aio";
  version = "0.0.1";

  # The upstream repository (github:neg-serg/Alkano-aio) was deleted: `git
  # ls-remote` and the authenticated API both answer 404 for v0.0.1, so
  # fetchFromGitHub can only work while a store copy survives. The same tree is
  # republished as a release asset of github:neg-serg/nixos-sources (the pattern
  # dpkg and mprime already use), and this fetches bytes that exist. The
  # tarball's root directory is the sourceRoot below, so `Alkano-aio/` still
  # lands where installPhase expects it.
  src = fetchurl {
    name = "Alkano-aio-${version}.tar.gz";
    url = "https://github.com/neg-serg/nixos-sources/releases/download/v1/Alkano-aio-${version}.tar.gz";
    hash = "sha256-6SlnHak5aRpDku8PpHh0YOILrqLCd7CK3Am7KsTomks=";
  };
  sourceRoot = "Alkano-aio-${version}";

  nativeBuildInputs = [
    hyprcursor # hyprcursor-util (extract/create)
    xcur2png # runtime dep of `hyprcursor-util --extract`
  ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/icons
    cp -r Alkano-aio/ $out/share/icons

    # Upstream is an XCursor-only theme. hyprcursor (Hyprland's native cursor
    # loader) refuses a theme without manifest.hl — libhyprcursor's
    # themeAccessible() checks exactly that — so Hyprland silently fell back to
    # XCursor and HYPRCURSOR_THEME pointed at nothing. Compile the hyprcursor
    # assets from the xcursor theme and ship them in the same theme directory,
    # which is where both loaders look for `Alkano-aio`.
    work="$(mktemp -d)"
    hyprcursor-util --extract "$out/share/icons/Alkano-aio" -o "$work"
    hyprcursor-util --create "$work/extracted_Alkano-aio" -o "$work"
    # hyprcursor-util names the output `theme_$NAME`, and the extracted name
    # comes from index.theme ("Extracted Theme"), hence the glob.
    cp -r "$work"/theme_*/. "$out/share/icons/Alkano-aio/"

    runHook postInstall
  '';

  meta = {
    description = "Alkano-aio cursor theme (republished source of the deleted mirror)";
    homepage = "https://github.com/neg-serg/nixos-sources/releases/tag/v1";
    license = lib.licenses.gpl3;
    platforms = lib.platforms.all;
    maintainers = [ lib.maintainers.neg-serg ];
  };
}
