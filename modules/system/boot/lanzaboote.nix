##
# Module: system/boot/lanzaboote
# Purpose: Lanzaboote Secure Boot UKI installation and signing with sbctl keys.
# Key options: features.security.lanzaboote.enable
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  enabled = config.lib.neg.enabled "security.lanzaboote";
  esp = config.boot.loader.efi.efiSysMountPoint;
  lcfg = config.boot.lanzaboote;
  recImage = config.system.build.recoveryImage or null;

  # Mirrors Lanzaboote's installHook, then installs sbctl-signed recovery UKI.
  # lzbt reads boot.json (already pointing at our modules.cer kernel with
  # module.sig_enforce=1) and GCs EFI/nixos plus EFI/Linux/nixos-*. Legacy BLS
  # *.conf files from non-Lanzaboote systemd-boot point into that GC'd directory,
  # so remove them after lzbt succeeds. Recovery goes to EFI/Linux/zz-recovery.efi:
  # outside lzbt's "nixos-" GC prefix, auto-discovered by systemd-boot as Type #2.
  installHook = pkgs.writeShellScriptBin "lanzaboote-install-hook" ''
    set -euo pipefail
    export PATH=${config.systemd.package}/lib/systemd:$PATH

    if [ ! -r ${lib.escapeShellArg (toString lcfg.privateKeyFile)} ] || [ ! -r ${lib.escapeShellArg (toString lcfg.publicKeyFile)} ]; then
      echo "Secure Boot keys not readable: ${toString lcfg.privateKeyFile} / ${toString lcfg.publicKeyFile}" >&2
      echo "Provision /var/lib/sbctl/keys (copied from existing sbctl keys) before switching." >&2
      exit 1
    fi

    ${lcfg.installCommand} \
      ${
        lib.escapeShellArgs [
          "--public-key=${toString lcfg.publicKeyFile}"
          "--private-key=${toString lcfg.privateKeyFile}"
          esp
        ]
      } \
      /nix/var/nix/profiles/system-*-link

    rm -f ${esp}/loader/entries/nixos-*.conf ${esp}/loader/entries/recovery.conf
    rm -f ${esp}/EFI/recovery/nixos-recovery.efi

    # Key enrollment is done by `sbctl enroll-keys` from Linux in Setup Mode;
    # this AMI firmware rejects time-based SetVariable from systemd-boot. Drop
    # staged .auth files so systemd-boot never attempts enrollment itself.
    rm -f ${esp}/loader/keys/auto/PK.auth ${esp}/loader/keys/auto/KEK.auth ${esp}/loader/keys/auto/db.auth
    rmdir ${esp}/loader/keys/auto ${esp}/loader/keys 2>/dev/null || true

    ${lib.optionalString (recImage != null) ''
      mkdir -p ${esp}/EFI/Linux
      ${pkgs.sbsigntool}/bin/sbsign \
        --key ${lib.escapeShellArg (toString lcfg.privateKeyFile)} \
        --cert ${lib.escapeShellArg (toString lcfg.publicKeyFile)} \
        ${recImage} \
        --output ${esp}/EFI/Linux/.zz-recovery.efi.tmp
      mv -f ${esp}/EFI/Linux/.zz-recovery.efi.tmp ${esp}/EFI/Linux/zz-recovery.efi

      # Non-fatal NVRAM registration/update (autofs-safe innermost source probe).
      rec_src=$(${pkgs.util-linux}/bin/findmnt -no SOURCE ${esp} 2>/dev/null | ${pkgs.coreutils}/bin/tail -n1) || rec_src=""
      if [ -n "$rec_src" ]; then
        rec_disk=$(${pkgs.util-linux}/bin/lsblk -no PKNAME "$rec_src" 2>/dev/null) || rec_disk=""
        rec_part=$(${pkgs.util-linux}/bin/lsblk -no PARTN "$rec_src" 2>/dev/null) || rec_part=""
        if [ -n "$rec_disk" ] && [ -n "$rec_part" ] && [ -b "/dev/$rec_disk" ]; then
          rec_num=$(${pkgs.efibootmgr}/bin/efibootmgr 2>/dev/null | ${pkgs.gnused}/bin/sed -n 's/^Boot\([0-9A-Fa-f]\{4\}\).*NixOS Recovery.*/\1/p' | ${pkgs.coreutils}/bin/head -n1) || rec_num=""
          if [ -n "$rec_num" ]; then
            ${pkgs.efibootmgr}/bin/efibootmgr -q -b "$rec_num" -l '\EFI\Linux\zz-recovery.efi' || echo "recovery: unable to update UEFI boot entry" >&2
          else
            ${pkgs.efibootmgr}/bin/efibootmgr -q -c \
              -d "/dev/$rec_disk" -p "$rec_part" \
              -L 'NixOS Recovery' -l '\EFI\Linux\zz-recovery.efi' \
              || echo "recovery: unable to register UEFI boot entry" >&2
          fi
        fi
      fi
    ''}
  '';
in
{
  imports = [ inputs.lanzaboote.nixosModules.lanzaboote ];

  config = lib.mkIf enabled {
    boot.lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
      # Cap ESP generations at 4 (the systemd-pcrlock / measuredBoot ceiling);
      # passed to `lzbt install --configuration-limit` by Lanzaboote's installCommand.
      configurationLimit = 4;
    };

    # switch-to-configuration runs installBootLoader on switch/boot (profile
    # already --set by switch-sudo and agent-switch). Lanzaboote's settings
    # inherit timeout, console-mode and editor from systemd-boot options.
    boot.loader.systemd-boot.enable = false;
    boot.loader.external.installHook = lib.mkForce "${installHook}/bin/lanzaboote-install-hook";

    environment.systemPackages = [
      pkgs.sbctl # Secure Boot key creation, enrollment and verification
    ];

    # nixpkgs compiles sbctl with legacy DatabasePath=/etc/secureboot; its presence
    # makes sbctl refuse to run ("old configuration detected") unless
    # /etc/sbctl/sbctl.conf exists. Point sbctl CLI at Lanzaboote's pkiBundle
    # (/var/lib/sbctl) and keep mutable databases outside the read-only /etc symlink.
    # NewConfig seeds Defaults (/var/lib/sbctl/keys/{PK,KEK,db}) and overlays these keys.
    environment.etc."sbctl/sbctl.conf".text = ''
      landlock: false
      keydir: /var/lib/sbctl/keys
      guid: /var/lib/sbctl/GUID
      files_db: /var/lib/sbctl/files.json
      bundles_db: /var/lib/sbctl/bundles.json
    '';
  };
}
