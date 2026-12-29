{
  lib,
  fetchurl,
  stdenvNoCC,
  zstd,
}:
stdenvNoCC.mkDerivation rec {
  pname = "consoleet-terminus";
  version = "4.49.1";

  src = fetchurl {
    url = "https://inai.de/files/consoleet/consoleet-terminus-${version}.tar.zst";
    hash = "sha256-IH+1gnJYRCm5uD3NIXBslFIs+vg2dq2uUjZkqWpp8SE=";
  };

  # zstd unpacks the .tar.zst source archive.
  nativeBuildInputs = [ zstd ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/fonts/opentype/consoleet-terminus
    cp ./*.otf $out/share/fonts/opentype/consoleet-terminus/
    install -Dm644 OFL.txt $out/share/doc/consoleet-terminus/OFL.txt
    runHook postInstall
  '';

  meta = {
    description = "Consoleet OpenType remakes of the Terminus bitmap font (jagged and smooth variants)";
    homepage = "https://inai.de/projects/consoleet/terminus";
    license = lib.licenses.ofl;
    platforms = lib.platforms.all;
  };
}
