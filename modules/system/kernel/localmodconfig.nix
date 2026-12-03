{
  lib,
  pkgs,
  neg,
  ...
}:

let
  # The kernel series: 7.3 (latest stable) instead of 6.18.x (nixpkgs
  # default). Cache-aware scheduling is the reason for the bump, and 7.3 is
  # the newest series OpenZFS 2.4.5 supports (see zfsArgs below). MT6639
  # Bluetooth needs no patches on >= 7.2: btusb.c carries
  # USB_DEVICE(0x13d3, 0x3588) and btmtk.c picks (num_altsetting > 1) ? 1 : 0;
  # both are in-tree. Kernels older than 7.2 (6.18.x LTS and below) are not
  # supported on this host.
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

  # ZFS 2.4.5 on 7.3. nixpkgs pins zfs_2_4 = 2.4.4 with
  # kernelMaxSupportedMajorMinor = "7.2", so on this kernel nixpkgs marks the
  # module broken, its postPatch greps META for the declared bounds (overriding
  # the attributes cannot move them), and userspace would stay 2.4.4 while the
  # module moves. OpenZFS 2.4.5 (2026-12-03) supports 4.18-7.3 and carries the
  # four API backports this host used to apply by hand (#19082). Both packages
  # are therefore rebuilt the way nixpkgs' own 2_4.nix calls generic.nix, with
  # the support window moved to 7.3 and no patches. The NixOS ZFS module
  # asserts modulePackage.version == package.version, hence the userspace
  # overlay below. Delete all of this when nixpkgs bumps to 2.4.5.
  zfsGeneric = pkgs.path + "/pkgs/os-specific/linux/zfs/generic.nix";
  zfsArgs = {
    kernelModuleAttribute = "zfs_2_4";
    version = "2.4.5";
    hash = "sha256-rKMz08ypffHFvbgcCWW8SYW+xotu65tZ6g1fai4XFu0=";
    kernelMinSupportedMajorMinor = "4.18";
    kernelMaxSupportedMajorMinor = "7.3";
    tests = {
      inherit (pkgs.nixosTests.zfs) series_2_4;
    };
    maintainers = [
      lib.maintainers.adamcstephens
      lib.maintainers.amarshall
    ];
  };
  # makeOverridable keeps `.override` on the result, which userspace callers
  # rely on (recovery.nix drops pyzfs with `enablePython = false`); applying
  # the inner arguments directly would hand back a bare derivation.
  makeZfs =
    packageSet: configFile:
    lib.makeOverridable (
      extra: packageSet.callPackage zfsGeneric (extra // { inherit configFile; }) zfsArgs
    ) { };
in
{
  # Userspace half of the ZFS bump; the kernel module is overridden in
  # boot.kernelPackages below, and both must report the same version.
  nixpkgs.overlays = [
    (
      _final: prev:
      let
        user = makeZfs prev "user";
      in
      {
        zfs_2_4 = user;
        zfs = user;
      }
    )
  ];
  # Use mkOverride 40 to beat hardware.nix's lib.mkForce (priority 50)
  # This ensures our minimized kernel is used even when hosts/trantor
  # forces LTS kernel via lib.mkForce
  boot.kernelPackages = lib.mkOverride 40 (
    let
      kernelPackages = pkgs.linuxKernel.packagesFor minimalKernel;
    in
    # Signing goes here rather than in the host's extraModulePackages list: the
    # nixpkgs ZFS module contributes `boot.kernelPackages.zfs_2_4` itself
    # (nixos/modules/tasks/filesystems/zfs.nix), so signing at the source covers
    # that entry too — and adding our own copy on top is what produced two
    # zfs-kernel drvs in the list. asus-ec-sensors is signed the same way, so
    # every consumer of these attributes gets the cert-bearing build.
    kernelPackages.extend (
      _self: super: {
        zfs_2_4 = neg.signKernelModule pkgs (
          pkgs.callPackage zfsGeneric {
            configFile = "kernel";
            # `self` is the fully extended set, so its kernel is the one nixpkgs'
            # option `apply` produced (randstructSeed) — the kernel that ends up
            # in the system. `super.kernel` is the pre-apply tree and would build
            # the module against different kernel headers.
            kernel = _self.kernel;
            # Same flags nixpkgs' linuxPackages scope injects: they carry
            # `cmd_sign`, so without them the module installs unsigned (no
            # .ko.cer) and the kernel's modules output cannot assemble
            # modules.cer. Both entries must name the kernel above.
            kernelModuleMakeFlags = _self.kernel.commonMakeFlags ++ [
              "KBUILD_OUTPUT=${_self.kernel.dev}/lib/modules/${_self.kernel.modDirVersion}/build"
              "DEPMOD=true"
              "INSTALL_MOD_STRIP=1"
              "KRUSTFLAGS=--remap-path-prefix=${_self.kernel.dev}/=/kernel/"
            ];
          } zfsArgs
        );
        asus-ec-sensors = neg.signKernelModule pkgs super.asus-ec-sensors;
      }
    )
  );
}
