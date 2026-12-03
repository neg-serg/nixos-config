{
  lib,
  pkgs,
  neg,
  repoRoot,
  ...
}:

let
  # Pure resolver: this file reads the repo in a top-level `let`, where
  # config.lib.neg.* is not available yet (module args are forced while the
  # module is being collected) — see lib/README.md → By name, not by path.
  r = neg.rooted repoRoot;

  # 7.2.x (latest) instead of 6.18.x (default): the ZFS module nixpkgs ships
  # (zfs_2_4 = 2.4.4) officially supports 7.2, and cache-aware scheduling is
  # the reason for the bump. MT6639 Bluetooth needs no patches on >= 7.2:
  # btusb.c carries USB_DEVICE(0x13d3, 0x3588) and btmtk.c picks
  # (num_altsetting > 1) ? 1 : 0; both are in-tree. Kernels older than 7.2
  # (6.18.x LTS and below) are not supported on this host.
  # Latest stable point release of the 7.3 series. nixpkgs' linux_7_3 still
  # points at the 7.3 release (modDirVersion 7.3.0), so the tarball comes from
  # kernel.org and is pinned by content hash. `linuxManualConfig` takes version,
  # modDirVersion and src as plain arguments, so they are passed explicitly in
  # `minimalKernel` below rather than smuggled in through an overrideAttrs.
  stableVersion = "7.3.1";
  stableSrc = pkgs.fetchurl {
    url = "https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-${stableVersion}.tar.xz";
    hash = "sha256-+llarZNzT4KcljwqkO98NnMiT9f9rntJQG45fN4t4jE=";
  };
  baseKernel = pkgs.linuxPackages_latest.kernel;

  # Kernel config = generated base + deliberate manual overlay
  # (H-series notes from the Jul-2026 kernel audit), merged in pure Nix.
  # builtins.toFile returns a string, so build.nix's isPath-based auto-
  # detection of `config` would not run — pass the parsed config explicitly
  # (mirrors build.nix's readConfig: CONFIG_*=y|m → isModular/dev outputs).
  mergeConfigs =
    baseText: overlayText:
    let
      symName =
        line:
        let
          m = lib.match "(# )?CONFIG_([A-Za-z0-9_]+)(=.*| is not set)?" line;
        in
        if m == null then null else lib.elemAt m 1;
      baseLines = lib.splitString "\n" baseText;
      overlayLines = lib.splitString "\n" overlayText;
      overlaySyms = lib.filter (l: symName l != null) overlayLines;
      overlayMap = lib.listToAttrs (
        map (l: {
          name = symName l;
          value = l;
        }) overlaySyms
      );
      baseSymNames = lib.filter (n: n != null) (map symName baseLines);
      baseSymSet = lib.listToAttrs (
        map (name: {
          inherit name;
          value = true;
        }) baseSymNames
      );
      hasBaseSym = name: builtins.hasAttr name baseSymSet;
      # base lines with overlay values substituted in place (no duplicates),
      # then overlay-only symbols appended at the end.
      baseOut = lib.concatMap (
        l:
        let
          s = symName l;
        in
        if s == null then [ l ] else [ (overlayMap.${s} or l) ]
      ) baseLines;
      overlayOnly = lib.concatMap (
        l:
        let
          s = symName l;
        in
        if s == null || hasBaseSym s then [ ] else [ l ]
      ) overlayLines;
    in
    lib.concatStringsSep "\n" (baseOut ++ overlayOnly);

  mergedText = mergeConfigs (builtins.readFile ./base.config) (builtins.readFile ./overlay.config);
  configfile = builtins.toFile "kernel.config" mergedText;
  readConfig =
    text:
    let
      matchLine =
        line:
        let
          m = lib.match "(CONFIG_[^=]+)=([ym])" line;
        in
        if m == null then
          [ ]
        else
          [
            {
              name = lib.elemAt m 0;
              value = lib.elemAt m 1;
            }
          ];
    in
    lib.listToAttrs (lib.concatMap matchLine (lib.splitString "\n" text));
  # Parsed .config for build.nix; named kernelConfig so the module-level
  # `config` argument stays available for feature lookups below.
  kernelConfig = readConfig mergedText;
  # Content tracking for rebuilds: include hash in extraMakeFlags
  # so derivation hash changes when .config content changes.
  configHash = builtins.hashFile "sha256" configfile;
  minimalKernel = pkgs.linuxManualConfig {
    inherit (baseKernel) features;
    version = stableVersion;
    modDirVersion = stableVersion;
    src = stableSrc;
    inherit configfile;
    config = kernelConfig;
    extraMakeFlags = [ "LOCALMODCONFIG_HASH=${configHash}" ];
    allowImportFromDerivation = false;
  };
in
{
  # Use mkOverride 40 to beat hardware.nix's lib.mkForce (priority 50)
  # This ensures our minimized kernel is used even when hosts/trantor
  # forces LTS kernel via lib.mkForce
  boot.kernelPackages = lib.mkOverride 40 (
    let
      kernelPackages = pkgs.linuxKernel.packagesFor minimalKernel;
    in
    # zfs_2_4 (2.4.4) declares support only through 7.2 (kernelMaxSupportedMajorMinor
    # in nixpkgs' zfs/2_4.nix), so nixpkgs marks the module broken on 7.3.x and
    # withholds --enable-linux-experimental. Both are cleared here: the ZFS root on
    # this host has to stay mountable. The four patches are the 7.3 API backports
    # from OpenZFS master (bvec_iter.bi_bvec_done -> bi_offset,
    # cpu_feature_enabled, iops->create without the flag arg, host fs for kernel
    # threads). OpenZFS 2.4.5 (2026-12-03) ships all four (#19082) and declares
    # Linux 7.3 support, but nixpkgs — checked 2026-12-04, including
    # nixos-unstable — still pins 2.4.4 with kernelMaxSupportedMajorMinor = 7.2.
    # On the bump to 2.4.5 delete the four patches, the broken override and
    # --enable-linux-experimental together: re-applying the backports fails as
    # already applied.
    #
    # Signing goes here rather than in the host's extraModulePackages list: the
    # nixpkgs ZFS module contributes `boot.kernelPackages.zfs_2_4` itself
    # (nixos/modules/tasks/filesystems/zfs.nix), so signing at the source covers
    # that entry too — and adding our own copy on top is what produced two
    # zfs-kernel drvs in the list. asus-ec-sensors is signed the same way, so
    # every consumer of these attributes gets the cert-bearing build.
    kernelPackages.extend (
      _self: super: {
        zfs_2_4 = neg.signKernelModule pkgs (
          super.zfs_2_4.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [
              (r.path "files/patches/zfs-7.3-bvec-bi-offset.patch")
              (r.path "files/patches/zfs-7.3-cpu-feature-enabled.patch")
              (r.path "files/patches/zfs-7.3-iops-create-no-flag.patch")
              (r.path "files/patches/zfs-7.3-kthread-host-fs.patch")
            ];
            configureFlags = (old.configureFlags or [ ]) ++ [ "--enable-linux-experimental" ];
            meta = (old.meta or { }) // {
              broken = false;
            };
          })
        );
        asus-ec-sensors = neg.signKernelModule pkgs super.asus-ec-sensors;
      }
    )
  );
}
