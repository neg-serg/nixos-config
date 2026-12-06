{
  config,
  lib,
  inputs,
  ...
}:
{
  # Route Hyprland and its portal to the flake-pinned versions
  # Gated behind features.gui.enable to avoid pkgs.hyprland evaluation on headless hosts
  config = lib.mkIf (config.lib.neg.enabled "gui") {
    nixpkgs.overlays = [
      # Hyprland overlays disabled — nixpkgs 0.55.4 is stable and works with
      # hyprlock/hypridle; hyprutils 0.14.0 from the inputs breaks both.
      # inputs.hyprland.overlays.hyprland-packages
      # inputs.xdg-desktop-portal-hyprland.overlays.default
      (final: prev: {
        # Six local patches for teardown crashes that 0.57.2 and aquamarine
        # 0.16.0 (both latest) still have; each is named after the call it
        # guards and turns a null or freed-backend dereference into a no-op
        # (frame and cursor set skipped, session fd polling stopped, idle timerfd
        # holding a weak self). Upstream carries no fix, and Hyprland must be
        # relinked against the patched aquamarine, hence the override below.

        # Re-checked 2026-12-04 against the pinned versions and upstream main:
        # all six paths are unchanged, so all six patches stay. Revisit only on
        # the next compositor or aquamarine bump.
        aquamarine = prev.aquamarine.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [
            ./null-backend-in-session-active.patch
            ./null-backend-in-drm-output-schedule-frame.patch
            ./dead-session-in-poll-fds.patch
            ./null-backend-in-drm-output-set-cursor.patch
            ./weak-self-in-idle-poll-fd.patch
          ];
        });

        hyprland = (prev.hyprland.override { aquamarine = final.aquamarine; }).overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ./null-backend-in-schedule-frame.patch ];
        });

        # No glass plugin on purpose: 0.57 ships blur materials natively
        # (decoration:blur:variant — frost, acrylic, drops, and so on), applied
        # globally. hyprliquid was never ported past 0.56 (IHyprRenderer::
        # m_renderData went with the rewritten renderer); per-window shaders
        # still come from HyprWindowShade.

        # All ported plugin recipes live in nixos-pkgs. Pass this module overlay's
        # original final/prev so the plugin ABI and every existing drvPath remain
        # unchanged; units, Lua and other host policy stay in this tree.
        hyprlandPlugins = import (inputs.neg-pkgs + "/packages/hyprland-plugins/overlay.nix") final prev;
      })
    ];
  };
}
