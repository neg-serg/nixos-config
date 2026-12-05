# environment.nix / files.nix / services.nix / plugins.nix / plugin-load.nix are
# helper modules imported by main.nix (or plugins.nix) as plain functions — not
# NixOS modules, so the entry is manual.
{
  imports = [
    ./main.nix
    ./ru-layout.nix
  ];
}
