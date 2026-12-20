{
  lib,
  fetchFromGitHub,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "segoe-ui";
  version = "0-unstable-2024-05-16";

  src = fetchFromGitHub {
    owner = "mrbvrz";
    repo = "segoe-ui-linux";
    rev = "a89213b7136da6dd5c3638db1f2c6e814c40fa84";
    hash = "sha256-0KXfNu/J1/OUnj0jeQDnYgTdeAIHcV+M+vCPie6AZcU=";
  };

  installPhase = ''
    install -d "$out/share/fonts/truetype"
    install -m644 "$src"/font/*.ttf "$out/share/fonts/truetype/"
  '';

  meta = {
    description = "Segoe UI font family for user interface text";
    homepage = "https://github.com/mrbvrz/segoe-ui-linux";
    license = {
      tag = "custom";
      shortName = "copyright";
      fullName = "Copyright (C) All rights reserved";
      url = "https://github.com/mrbvrz/segoe-ui-linux/raw/refs/heads/master/license.txt";
      free = false;
    };
    platforms = lib.platforms.all;
  };
}
