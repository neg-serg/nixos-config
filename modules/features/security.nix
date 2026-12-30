{
  lib,
  mkBool,
  mkOpt,
  ...
}:
let
  # One AppArmor state per daemon. Profiles themselves live in
  # modules/security/apparmor.nix; see modules/security/apparmor.nix.
  mkState =
    daemon:
    lib.mkOption {
      type = lib.types.enum [
        "disable"
        "complain"
        "enforce"
      ];
      default = "complain";
      description = "AppArmor state for the ${daemon} profile: disable (not loaded at all), complain (denials are logged but allowed), enforce (denials are blocked). Flip to enforce only after a boot with this profile in complain has been reviewed.";
      example = "enforce";
    };
in
{
  options.features.security = {
    # TPM-backed passwordless sudo: a non-exportable SSH key in the TPM
    # (tpm2-pkcs11, empty PIN) + pam_ssh_agent_auth for `sudo`. Enable only
    # after fTPM is on in UEFI, or boot stalls waiting for tpmrm.
    # See modules/security/tpm-sudo.nix.
    tpmSudo = {
      enable = mkBool "TPM-backed passwordless sudo (tpm2-pkcs11 + pam_ssh_agent_auth)" false;
      authorizedKeys = mkOpt (lib.types.listOf lib.types.str) [ ] ''
        Public keys allowed to authenticate `sudo` through the TPM-backed
        ssh-agent path. They are written to the dedicated
        /etc/ssh/tpm_sudo_authorized_keys.d/<main user> file; ordinary SSH login
        keys are never read by that path and must not be reused here.
      '';
    };
    # Lock runtime module loading at boot (nixpkgs security.lockKernelModules →
    # kernel.modules_disabled=1 after systemd-modules-load). Everything needed
    # afterwards must be pre-loaded or built-in. Off since 2026-09-29 to test
    # hotplug gear; the last segment must stay `.enable`, or
    # `lib.neg.enabled` reads false forever (guard: flake/checks/feature-flags.nix).
    lockKernelModules.enable = mkBool "Lock kernel module loading after boot (kernel.modules_disabled=1); requires everything needed to be pre-loaded via boot.kernelModules or built-in" false;
    # Enforce module signatures without modules_disabled=1: embeds modules.cer
    # into the boot image via rebuildImage and sets module.sig_enforce=1, so
    # kmodigest-signed modules (including hotplug) load and foreign .ko files do.
    # Requires the booted kernel's rebuildImage path, see module-signature-enforce.nix.
    moduleSigEnforce.enable = mkBool "Require valid signatures for all kernel modules (module.sig_enforce=1); embeds modules.cer into the boot image so nix-built hotplug modules still load while unsigned .ko files are rejected" false;
    # Lanzaboote Secure Boot UKI installation/signing with sbctl keys in
    # /var/lib/sbctl (modules/system/boot/lanzaboote.nix). Off keeps stock
    # systemd-boot installation. Keys in /var/lib/sbctl must exist before switching.
    lanzaboote.enable = mkBool "Install signed Secure Boot UKIs via Lanzaboote using sbctl keys in /var/lib/sbctl (keeps systemd-boot menu; keys must exist in /var/lib/sbctl beforehand)" false;
    # Agent-triggered activation of the /etc/nixos flake
    # (modules/security/agent-switch.nix): a root-owned oneshot unit plus a
    # polkit rule that allows only `systemctl start nixos-agent-rollout.service`,
    # so a rollout no longer needs the maintainer at the keyboard. The cost is
    # the flip side of the removed `nixos-rebuild` NOPASSWD entry: whatever can
    # write the flake can request a switch, i.e. root for the main user —
    # deliberately, and with the verified-artifact gate in that module as the
    # only guardrail. Off by default; system.rolloutWatch requires it.
    agentSwitch.enable = mkBool "Agent-triggered root switch of the /etc/nixos flake (agent rollout without the maintainer)" false;
    # AppArmor confinement for the network-facing daemons. Generated from each
    # daemon's package closure in modules/security/apparmor.nix; all of them
    # ship in "complain" so the first switch is log-only. The last four are
    # session services: the profile attaches to the binary path, so it confines
    # them too (they are the ones with no unit hardening of their own).
    apparmor = {
      enable = mkBool "AppArmor confinement for network-facing daemons (sshd, unbound, AdGuard Home, ntfy, avahi, sing-box, transmission, aria2)" false;
      sshd = mkState "sshd";
      unbound = mkState "unbound";
      adguardhome = mkState "adguardhome";
      ntfy = mkState "ntfy";
      avahi = mkState "avahi";
      singbox = mkState "sing-box";
      transmission = mkState "transmission";
      aria2 = mkState "aria2";
    };
  };
}
