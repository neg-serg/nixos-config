# Bound user-space resource classes without capping individual applications:
# systemd 262 has no manager-wide DefaultMemoryMax/DefaultCPUQuota, and GUI apps
# share session-1.scope, so a ceiling there would cap the whole desktop. Only the
# slices below bound whole classes; a per-app cgroup exists only for units.
{ lib, ... }:
{
  systemd.user.slices = {
    app = {
      description = "Application Slice (bounded)";
      # Soft ceiling only: the bar, notifications and camilladsp live here, and a
      # MemoryMax kill would cost the session — MemoryHigh throttles by reclaim.
      # MemorySwapMax is the real guard: the 507G swap would otherwise let a
      # runaway app thrash for hours instead of slowing down. No CPU quota:
      # interactive work needs bursts, and CPUWeight already sets class priority.
      sliceConfig = {
        MemoryHigh = "40G";
        MemorySwapMax = "12G";
      };
    };

    background = {
      description = "Background Slice (bounded)";
      sliceConfig = {
        # High throttles, Max kills. The crawler runs a real browser in
        # rootless podman, and a page with heavy JS can hold several GB and all
        # the cores it gets: 6G/12G and 4 cores leave the crawler comfortable
        # while still keeping the class away from the interactive work.
        MemoryHigh = "6G";
        MemoryMax = "12G";
        MemorySwapMax = "2G";
        CPUQuota = "400%";
      };
    };
  };

  # devmon is declared by nixpkgs as a user service and defaults to app.slice.
  # Removable-media mounting has no interactive peak, so it belongs in the
  # bounded background class.
  systemd.user.services.devmon.serviceConfig.Slice = lib.mkDefault "background.slice";
}
