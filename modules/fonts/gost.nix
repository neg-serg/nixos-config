{
  lib,
  fetchurl,
  stdenvNoCC,
  unzip,
}:
let
  version = "20260513003902";
  archive = "https://web.archive.org/web/${version}";
in
stdenvNoCC.mkDerivation {
  pname = "gost-fonts";
  inherit version;

  srcs = [
    (fetchurl {
      name = "GOST_type_A.zip";
      url = "${archive}/https://stroydocs.com/web/info/gost_fonts/files/GOST_type_A.zip";
      hash = "sha256-R6JxAeUi4JNUNdLqqebmg4Lc0QRf3OcaZU6gmC7gkYQ=";
    })
    (fetchurl {
      name = "GOST_type_B.zip";
      url = "${archive}/http://stroydocs.com/web/info/gost_fonts/files/GOST_type_B.zip";
      hash = "sha256-XLADDt2gW0wxaZbJJd/J7Y27hv8DkG9FZPDwJI79myg=";
    })
    (fetchurl {
      name = "isocpeur.zip";
      url = "${archive}/https://stroydocs.com/web/info/gost_fonts/files/isocpeur.zip";
      hash = "sha256-RbkrLkOySqICXuB/BkW+EbVckm8tYbUrPztiYU5G9bI=";
    })
  ];

  dontBuild = true;

  unpackPhase = ''
    for src in $srcs; do
      ${lib.getExe unzip} -j "$src"
    done
  '';

  installPhase = ''
    install -d "$out/share/fonts/truetype/gost"
    install -m644 ./*.ttf "$out/share/fonts/truetype/gost/"
  '';

  meta = {
    description = "Russian engineering fonts (GOST type A/B and ISOCPEUR)";
    homepage = "https://stroydocs.com/info/gost_fonts";
    license = {
      tag = "custom";
      shortName = "copyright";
      fullName = "Copyright (C) All rights reserved";
      url = "https://en.wikipedia.org/wiki/All_rights_reserved";
      free = false;
    };
    platforms = lib.platforms.all;
  };
}
