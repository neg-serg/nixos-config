#
# sonda — a file manager that finds files by what is inside them (features.gui.sonda)
#

# Upstream: https://github.com/k4ditano/sonda (MIT). Its window is a pleamar
# scene, so it needs pleamar or pleamar-wm on PATH; the package is `pkgs.neg.sonda`.

# Installs the binary and nothing else: `sonda` starts its reader on demand, and
# a permanent `sonda daemon` would walk the whole home and hold the GPU from
# login. The models are not in the store: `sonda setup` fetches EmbeddingGemma 2
# (865 MB) into $XDG_DATA_HOME/sonda/models, idempotent, once after a switch.

# The shipped portal (`UseIn=pleamar`) is not wired into `xdg.portal`: this
# session runs XDG_CURRENT_DESKTOP=Hyprland, where the GTK portal is the file
# chooser (modules/user/xdg.nix), and switching would take that from every other
# program.
#
{
  lib,
  pkgs,
  config,
  ...
}:
let
  onDemand = config.lib.neg.onDemand pkgs;
in
{
  config = lib.mkIf (config.lib.neg.enabled "gui" && config.features.gui.sonda.enable) {
    environment.systemPackages = [
      (onDemand {
        name = "sonda";
        attr = "sonda";
      }) # file manager for pleamar-wm, searching files by what they contain
      (pkgs.makeDesktopItem {
        name = "sonda";
        desktopName = "Sonda";
        exec = "sonda";
        icon = "system-file-manager";
        categories = [
          "System"
          "FileManager"
        ];
        mimeTypes = [ "inode/directory" ];
      })
    ];
  };
}
