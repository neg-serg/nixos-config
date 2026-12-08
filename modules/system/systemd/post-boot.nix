{
  lib,
  config,
  neg,
  ...
}:
let
  # Defer the unit under the post-boot target.
  mkPostBoot = _: {
    wantedBy = lib.mkForce [ "post-boot.target" ];
  };
in
{
  # Non-critical background services, started once the boot is over.
  #
  # Do NOT pull this target in from multi-user.target/graphical.target: a unit
  # that a target wants is implicitly ordered *before* that target, so every
  # "deferred" service would gate the boot again. Measured 2026-11-29: the
  # flohmarkt bootstrap alone held multi-user.target at 9.6 s. The timer starts
  # the target after boot instead, and nothing in the boot transaction waits
  # for it. OnBootSec counts from the boot, so a headless host needs no
  # graphical.target either.
  #
  # The timer is not called post-boot.timer on purpose: nixpkgs ships a
  # post-boot.service (powerManagement.bootCommands) that such a name would
  # conventionally belong to, and it has nothing to do with this target.
  imports = [
    # mkTimer emits top-level `systemd.*` keys; this module declares its own, so
    # the fragment joins as an inline module instead of a merging `//`.
    {
      config = (neg.systemdUser lib).mkTimer {
        name = "post-boot-deferred";
        timerDescription = "Start post-boot background services once the boot is over";
        unit = "post-boot.target";
        onBootSec = "10s";
        networkOnline = false;
        # A target trigger, not a task: no oneshot service is emitted.
        service = false;
      };
    }
  ];

  systemd.targets.post-boot = {
    description = "Post-boot background services";
  };

  # Defer heavier services to post-boot when enabled.
  systemd.services = {
    # Network: move iwd out of critical path (starts after graphical)
    iwd = lib.mkIf (config.networking.wireless.iwd.enable or false) (mkPostBoot "iwd");

    # Libvirt stack after graphical
    libvirtd = lib.mkIf (config.virtualisation.libvirtd.enable or false) (mkPostBoot "libvirtd");
    "libvirt-guests" = lib.mkIf (config.virtualisation.libvirtd.enable or false) (
      mkPostBoot "libvirt-guests"
    );

    # Ollama model server
    ollama = lib.mkIf (config.services.ollama.enable or false) (mkPostBoot "ollama");

    # The local DNS stack stays on the boot path: the resolver has to answer
    # before anything that comes up with the network, so it is not deferred.
    # Without the post-boot override the upstream unit keeps its own
    # multi-user.target (and, for unbound, nss-lookup.target) install rules.
    adguardhome = lib.mkIf (config.services.adguardhome.enable or false) {
      # Ensure DNS chain is ready before AdGuard binds on 53
      after =
        lib.optional (config.services.unbound.enable or false) "unbound.service"
        ++ lib.optional (config.services.resolved.enable or false) "systemd-resolved.service";
      wants = lib.optional (config.services.unbound.enable or false) "unbound.service";
    };

  };
}
