# Retro phosphor kitty window class `--class crt` (features.gui.retroTerm).
# Launches kitty as its own process (never --single-instance) so palette
# switches and the bitmap font never touch the shared `term` daemon.
{
  lib,
  pkgs,
  config,
  neg,
  ...
}:
let
  consoleetTerminus =
    pkgs.callPackage (config.lib.neg.path "modules/fonts/consoleet-terminus.nix")
      { };
  kittyConfLive = config.lib.neg.live "files/kitty";
  crtConfig = "${config.lib.neg.homeDir}/.config/kitty/crt.conf";

  kittyCrt = pkgs.writeShellScriptBin "kitty-crt" ''
    exec ${lib.getExe pkgs.kitty} --class crt --config "${crtConfig}" "$@"
  '';
in
{
  config = lib.mkIf (config.lib.neg.enabled "gui.retroTerm") (
    lib.mkMerge [
      {
        fonts.packages = [
          consoleetTerminus # Consoleet Terminus OTF remakes (Cyrillic included)
        ];

        environment.systemPackages = [
          kittyCrt # launcher for the retro `crt` kitty class
        ];
      }

      (neg.mkHomeFiles {
        # Live links: palette/font edits land on load_config_file (kitty_mod+r>r).
        ".config/kitty/crt.conf".source = "${kittyConfLive}/crt.conf";
        ".config/kitty/crt-amber.conf".source = "${kittyConfLive}/crt-amber.conf";
        ".config/kitty/crt-green.conf".source = "${kittyConfLive}/crt-green.conf";
        ".config/kitty/crt-vga.conf".source = "${kittyConfLive}/crt-vga.conf";

        # StartupWMClass lets the window switcher resolve --class crt to an icon
        # and name (same role as windowClassApps in xdg.nix).
        ".local/share/applications/crt.desktop".text = ''
          [Desktop Entry]
          Type=Application
          Name=Retro CRT terminal
          Comment=Consoleet Terminus and phosphor palette in kitty (the crt class)
          Exec=kitty-crt
          Icon=kitty
          Terminal=false
          NoDisplay=true
          StartupWMClass=crt
        '';
      })
    ]
  );
}
