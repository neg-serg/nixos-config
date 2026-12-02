inputs: final: prev: {
  # nixpkgs' hyprland wraps binutils, pciutils, pkgconf and hyprland-guiutils
  # into its runtime PATH (wrapRuntimeDeps). hyprland-guiutils is installed
  # system-wide anyway (modules/user/nix-maid/apps/gui-apps.nix), so keeping
  # the wrapper off saves the wrapper itself and three build-time tools in the
  # compositor's closure.
  hyprland = prev.hyprland.override { wrapRuntimeDeps = false; };
  # nixpkgs records propagatedBuildInputs as their *dev* outputs (make-derivation
  # maps them through getDev), so an icon theme's fallback propagation dragged
  # build-time dev trees into every runtime closure that wants it:
  # kora-icon-theme -> breeze-icons-dev -> qtsvg-dev -> qtbase-dev ->
  # vulkan-headers, plus gtk3-dev/icu4c-dev/hicolor-dev — 78 exclusive paths and
  # 133 MiB that nothing else needs. Kora only wants the fallback themes
  # themselves (its index.theme inherits "breeze,hicolor"), so propagate their
  # out outputs instead: getDev of a store-path string is that string.
  kora-icon-theme = prev.kora-icon-theme.overrideAttrs (_: {
    propagatedBuildInputs = [
      "${prev.adwaita-icon-theme}"
      "${prev.kdePackages.breeze-icons}"
      "${prev.hicolor-icon-theme}"
    ];
  });
  # Waylandar is a standalone Quickshell calendar/dashboard. Its recipe is
  # neg-pkgs' now (`waylandar`); the system still carries only an on-demand
  # launcher, and `modules/user/waylandar.nix` keeps the unit and the theme.
  # RustGIS — desktop GIS built from the prebuilt upstream release binaries
  # (~200 MB of ELF). Exposed here so the flake carries `.#rustgis` and the
  # system only installs an on-demand launcher
  # (modules/user/nix-maid/apps/gui-apps.nix).
  # Patched Vivaldi build (wayland flags, bundled libffmpeg RUNPATH); the system
  # only carries a launcher.
  # hypr-kdeconnect-fix — RemoteDesktop portal backend bridging KDE Connect /
  # Deskflow input to the wlroots virtual-input protocols Hyprland exposes.
  # hyprqt6engine — not in the pinned nixpkgs yet, pinned locally (see
  # packages/hyprqt6engine). Qt6 platform theme + widget style for Hyprland;
  # the session selects it via QT_QPA_PLATFORMTHEME=hyprqt6engine and feeds it
  # ~/.config/hypr/hyprqt6engine.conf (modules/user/nix-maid/gui/qt.nix).
  # wl and its Vicinae extension: both recipes belong to github:neg-serg/wl
  # (`package.nix`, `vicinae/package.nix`) and are built against this package
  # set, so the `pkgs.wl` / `pkgs.wl-switcher` names stay unchanged.
  wl = final.callPackage (inputs.wl + "/package.nix") { };
  wl-switcher = final.callPackage (inputs.wl + "/vicinae/package.nix") { };
  # The two extensions with no subject repository: sources and recipes live in
  # github:neg-serg/vicinae-extensions and are built against this package set, so
  # the `pkgs.hyprwhspr` / `pkgs.wallhaven` names stay unchanged.
  hyprwhspr = final.callPackage (inputs.vicinae-extensions + "/hyprwhspr.nix") { };
  wallhaven = final.callPackage (inputs.vicinae-extensions + "/wallhaven.nix") { };
  # The aura extension belongs to github:neg-serg/aurora (`vicinae/package.nix`),
  # where the diary it drives lives; the host keeps the preferences and the
  # extension symlink.
  aura = final.callPackage (inputs.aurora + "/vicinae/package.nix") { };

  # ArtCraft suite: the apps are on-demand roots
  # (modules/user/nix-maid/apps/craft-apps.nix) built on first launch, so the
  # system generation carries launchers and desktop entries only. VectorCraft,
  # SoundCraft, DeckCraft, GridCraft, WordCraft and the shared `craft-fonts`
  # bundle come from nixpkgs now — its recipes are newer than the local copies
  # used to be (the 2026-11-21 nixpkgs bump inverted the gap). FigCraft,
  # SolidCraft and Craft Anything are still built here: nixpkgs has no recipe.

  # hyprscratch: patched to exit after 5 event-listener failures
  # so systemd Restart=always can restart it with fresh Hyprland IPC env.
  hyprscratch =
    inputs.hyprscratch.packages.${prev.stdenv.hostPlatform.system}.default.overrideAttrs
      (old: {
        patches = (old.patches or [ ]) ++ [ ./hyprscratch-keepalive-fix.patch ];
      });

  # The pin and its five patches live in nixos-pkgs. Apply the override through
  # this overlay's prev: importing it from the later neg-pkgs overlay would
  # select a different package set and change the derivation.
  vicinae = import (inputs.neg-pkgs + "/packages/vicinae/override.nix") prev;

}
