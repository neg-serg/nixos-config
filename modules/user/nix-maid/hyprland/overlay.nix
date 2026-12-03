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
      # Hyprland overlays disabled — nixpkgs 0.55.4 is stable and compatible with hyprlock/hypridle
      # inputs.hyprland.overlays.hyprland-packages  # disabled: hyprutils 0.14.0 breaks hyprlock/hypridle
      # inputs.xdg-desktop-portal-hyprland.overlays.default  # disabled: see above
      (final: prev: {
        # The compositor's one local patch. On 0.57.2 a deferred config-property refresh
        # (`CPropRefresher::refreshProp`, an idle callback) can damage a monitor after the
        # aquamarine backend it would schedule a frame on is gone, and `CMonitor::scheduleFrame`
        # dereferences that backend unguarded — SIGSEGV inside `Aquamarine::CBackend::hasSession`
        # with a null `this`. Four dumps on 2026-11-23 (~/.cache/hyprland): the login at 15:54,
        # the two `nixos-rebuild switch` runs at 18:30 and 18:52 that restarted maid-activation
        # and rewrote ~/.config/hypr, and the login at 19:28. Upstream has no fix and nixpkgs
        # carries 0.57.2, so the guard skips the frame; the next damage from a backend that
        # exists schedules the redraw.
        #
        # Aquamarine 0.16.0 (the nixpkgs bump turned 0.15.1 into it) has the same shape one
        # layer down: a page-flip event can outlive the backend it belongs to, and
        # `CDRMBackend::handlePageFlip` then queries `sessionActive()`, which reads a cleared
        # owner and SIGSEGVs. That is the fifth dump of the day, 19:34 right after login — the
        # compositor cannot reach a guard inside the library, so the library's own query
        # answers false when its owner is gone (0.16.0 is the last release; both callers only
        # act on the answer). Hyprland has to be relinked against it, hence the override.
        #
        # Two more teardown races surfaced in the cores of the 2026-11-23 20:31 login loop,
        # both outside the guards above. (1) `CDRMOutput::scheduleFrame` dereferenced its two
        # weak pointers unguarded and called `CBackend::addIdleEvent` with a null `this`
        # (core: rdi = 0, path `CPointerManager::attemptHardwareCursor` ->
        # `CDRMAtomicImpl::moveCursor`; the Hyprland-side guard sits in `CMonitor::scheduleFrame`
        # and never sees this call). (2) `CSession::pollFDs` handed the consumer's event loop
        # callbacks that capture a raw `this`; after a teardown freed the session they still ran
        # `libseat_dispatch` aborted on its `assert(seat && seat->impl)` (core: the freed
        # session with `libseatHandle == nullptr`, seatName already a dangling string).
        #
        # The hyprcursor animation tick found a fourth path after those guards (dumps at 21:23,
        # 21:38 and 21:54): a config reload detaches the implementation's CBackend, then
        # `CDRMOutput::setCursor` logs a bad/unready cursor buffer through the null
        # `backend->backend` (SIGSEGV in `CBackend::log`; path `CPointerManager::
        # attemptHardwareCursor` -> `setHWCursorBuffer` -> `setCursor`). A detached backend
        # cannot set a cursor, so the guard returns early and the next tick re-arms it.
        #
        # The 240 s idle timerfd was the fifth path: after the backend was gone the wayland
        # event loop kept the idle poll source registered, the fd number was reused, and the
        # callback ran `dispatchIdle` on a dead CBackend (crashes every four minutes at 22:02,
        # 22:06, 22:10 and 22:18; core: the faulting `this + 0x268` is outside the object). The
        # callback now holds the backend's weak self and no-ops once it expired.
        #
        # Re-checked 2026-12-04 against the pinned 0.57.2 / 0.16.0 (still the
        # latest releases) and upstream main: the null-backend, dead-session,
        # cursor and idle-poll paths are unchanged, so all six patches stay.
        # Revisit only on the next compositor or aquamarine bump.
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
        # (decoration:blur:variant — frost, acrylic, prism, haze, aurora, drops,
        # water, ripple, heat_shimmer, fluid_jar in src/render/gl/blur/), applied
        # globally. hyprliquid was never ported past 0.56 (`IHyprRenderer::
        # m_renderData` went with the rewritten renderer), and per-window shaders
        # still come from HyprWindowShade.

        # All ported plugin recipes live in nixos-pkgs. Pass this module overlay's
        # original final/prev so the plugin ABI and every existing drvPath remain
        # unchanged; units, Lua and other host policy stay in this tree.
        hyprlandPlugins = import (inputs.neg-pkgs + "/packages/hyprland-plugins/overlay.nix") final prev;
      })
    ];
  };
}
