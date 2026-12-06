inputs: final: prev: {
  # wrapRuntimeDeps wraps binutils, pciutils, pkgconf and hyprland-guiutils into the
  # runtime PATH. hyprland-guiutils is installed system-wide anyway
  # (modules/user/nix-maid/apps/gui-apps.nix), so turning the wrapper off saves it and
  # three build-time tools in the compositor's closure.
  hyprland = prev.hyprland.override { wrapRuntimeDeps = false; };
  # nixpkgs records propagatedBuildInputs through getDev, so kora's fallback theme
  # propagation dragged kora->breeze-icons-dev->qtsvg-dev->qtbase-dev->vulkan-headers
  # (plus gtk3/icu4c/hicolor dev trees) into every runtime closure: 78 exclusive paths
  # and 133 MiB. Kora only wants the themes themselves ("breeze,hicolor"), so propagate
  # their out paths — getDev of a store-path string is that string.
  kora-icon-theme = prev.kora-icon-theme.overrideAttrs (_: {
    propagatedBuildInputs = [
      "${prev.adwaita-icon-theme}"
      "${prev.kdePackages.breeze-icons}"
      "${prev.hicolor-icon-theme}"
    ];
  });
  # Waylandar, RustGIS, Vivaldi, hypr-kdeconnect-fix and hyprqt6engine are
  # provided by neg-pkgs; their launchers/units stay in modules/.
  # wl and its Vicinae extension: both recipes are github:neg-serg/wl's own
  # (`package.nix`, `vicinae/package.nix`), so the `pkgs.wl` / `pkgs.wl-switcher` names stay.
  wl = final.callPackage (inputs.wl + "/package.nix") { };
  wl-switcher = final.callPackage (inputs.wl + "/vicinae/package.nix") { };
  # The two extensions with no subject repository: github:neg-serg/vicinae-extensions owns
  # their sources and recipes, so the `pkgs.hyprwhspr` / `pkgs.wallhaven` names stay.
  hyprwhspr = final.callPackage (inputs.vicinae-extensions + "/hyprwhspr.nix") { };
  wallhaven = final.callPackage (inputs.vicinae-extensions + "/wallhaven.nix") { };
  # aura extension: github:neg-serg/aurora (`vicinae/package.nix`), where the diary it
  # drives lives; the host keeps the preferences and the extension symlink.
  aura = final.callPackage (inputs.aurora + "/vicinae/package.nix") { };

  # ArtCraft: app roots are on-demand (modules/user/nix-maid/apps/craft-apps.nix), so the
  # system generation carries launchers and desktop entries only. VectorCraft, SoundCraft,
  # DeckCraft, GridCraft, WordCraft and `craft-fonts` come from nixpkgs (newer since the
  # 2026-11-21 bump); FigCraft, SolidCraft and Craft Anything are still built here.

  # The keep-alive fix (exit after three event-listener failures so Restart=always
  # restarts it with fresh Hyprland IPC state) lives in the fork.
  hyprscratch = inputs.hyprscratch.packages.${prev.stdenv.hostPlatform.system}.default;

  # Pin and five patches live in nixos-pkgs. Apply the override through this overlay's
  # prev: the later neg-pkgs overlay would select another package set and change the drv.
  vicinae = import (inputs.neg-pkgs + "/packages/vicinae/override.nix") prev;

  # `flatpak` is here only for the portal interface XML (fed to gdbus-codegen) and the
  # PATH wrapGApps adds; nothing links libflatpak and no Flatpak app runs here, so
  # dropping both keeps the manager out of the closure (tests fake their own binary).
  xdg-desktop-portal = prev.xdg-desktop-portal.overrideAttrs (old: {
    mesonFlags = (old.mesonFlags or [ ]) ++ [ "-Dflatpak-interfaces=disabled" ];
    buildInputs = builtins.filter (pkg: (pkg.pname or "") != "flatpak") (old.buildInputs or [ ]);
  });

}
