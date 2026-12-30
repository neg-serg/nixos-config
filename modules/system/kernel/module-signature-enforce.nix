##
# Module: system/kernel/module-signature-enforce
# Purpose: Enforce module signatures (module.sig_enforce=1) without breaking hotplug.
# Key options: features.security.moduleSigEnforce.enable
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
let
  enabled = config.lib.neg.enabled "security.moduleSigEnforce";
  kernel = config.boot.kernelPackages.kernel;
  rebuiltImage = config.boot.kernelPackages.rebuildImage {
    modulesTree = config.system.modulesTree;
  };
  rebuiltKernelPath = "${rebuiltImage}/${kernel.target}";
in
{
  config = lib.mkIf enabled {
    boot.kernelParams = [ "module.sig_enforce=1" ];

    # NixOS boots plain kernel/bzImage with an empty keyring; rebuildImage inserts
    # modules.cer (kmodigest certs for all nix-built modules) into system_extra_cert.
    # systemd-boot reads boot.json, which bootspec.writer writes after systemBuilderCommands
    # (top-level.nix), so patch it after the default writer. Recovery UKI keeps plain kernel
    # and cmdline (no sig_enforce) as rescue. Size buffer: overlay.config H30 (insert-sys-cert
    # fails the build if modules.cer exceeds CONFIG_SYSTEM_EXTRA_CERTIFICATE_SIZE).
    system.systemBuilderCommands = lib.mkAfter ''
      ln -sf -- ${rebuiltKernelPath} $out/kernel
    '';

    boot.bootspec.writer =
      options.boot.bootspec.writer.default
      + "\n"
      + ''
        ${pkgs.buildPackages.jq}/bin/jq --arg kernel ${lib.escapeShellArg rebuiltKernelPath} --sort-keys \
          '."org.nixos.bootspec.v1".kernel = $kernel' \
          "$out/boot.json" > "$out/boot.json.tmp"
        mv "$out/boot.json.tmp" "$out/boot.json"
      '';
  };
}
