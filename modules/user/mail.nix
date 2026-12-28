{
  config,
  lib,
  pkgs,
  ...
}:
let
  enabled = config.lib.neg.enabled "mail";
  onDemand = config.lib.neg.onDemand pkgs;
  mailtoNeomutt = pkgs.writeShellApplication {
    name = "mailto-neomutt";
    text = ''
      export XDG_CONFIG_HOME="''${XDG_CONFIG_HOME:-$HOME/.config}"
      unset LD_LIBRARY_PATH LD_PRELOAD NIX_LD NIX_LD_LIBRARY_PATH
      exec ${lib.getExe pkgs.kitty} --class neomutt --title "Compose email (neomutt)" -e /run/current-system/sw/bin/neomutt "$@"
    '';
  };
in
{
  # Core mail CLI clients install at the system level so they are available
  # even outside the shell sessions — but only when the mail stack is on: the
  # service/config side lives in modules/user/nix-maid/sys/mail.nix behind the
  # same flag, and a host that turns mail off should not keep the clients.
  # neomutt is a full-screen reader nobody scripts against, so it is an
  # on-demand launcher: the system generation carries the wrapper, the binary
  # is built and rooted under ~/.local/state/nix-apps on the first run.
  config = lib.mkIf enabled {
    environment.systemPackages = [
      (onDemand {
        name = "himalaya";
        attr = "himalaya";
      }) # async email CLI with IMAP/SMTP sync + TUI prompts, built on first use
      pkgs.kyotocabinet # DB backend for himalaya cache (faster than sqlite)
      (onDemand {
        name = "neomutt";
        attr = "neomutt";
      }) # terminal mail client for full-screen workflows, built on first use
      pkgs.vdirsyncer # Cal/CardDAV sync to keep contacts/calendars local
      mailtoNeomutt # mailto: compose handler launching neomutt in a kitty window
      (pkgs.makeDesktopItem {
        name = "mailto-neomutt";
        desktopName = "Compose email (neomutt)";
        exec = "${lib.getExe mailtoNeomutt} %u";
        icon = "mail-send";
        terminal = false;
        mimeTypes = [ "x-scheme-handler/mailto" ];
      }) # desktop registration for x-scheme-handler/mailto
    ];
  };
}
