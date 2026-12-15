# Pure assertions over the `lib.neg.enabled "<path>"` call sites and the
# effective-flag resolver — eval-only, wired into flake/checks/feature-flags.nix
# as the "feature-flags" check.
#
# `enabled` resolves `features.<path>.enable`; a path that no module declares
# (a typo, or an option declared without the `.enable` suffix) silently reads
# false, so the gate dies quietly instead of failing. That is how
# `lib.neg.enabled "security.lockKernelModules"` kept nixpkgs'
# security.lockKernelModules disabled no matter what the feature flag said
# (modules/features/security.nix declared it without `.enable`).
#
# Source discovery is a plain text scan of the .nix files under modules/ and
# hosts/: comment lines are skipped, and only single-line double-quoted calls
# are seen (a path built by interpolation is not checked — keep flags literal).
# Relation edges in lib/feature-requires.nix are checked against the same option
# tree so a typo in requires/blockedBy cannot silently read false.
{
  lib,
  featuresOptions,
}:
let
  sources =
    lib.filesystem.listFilesRecursive ../modules ++ lib.filesystem.listFilesRecursive ../hosts;

  nixSources = builtins.filter (f: lib.hasSuffix ".nix" (toString f)) sources;

  # `lib.neg.enabled "gui.qt"` → "gui.qt"; null for every other line.
  flagOf =
    line:
    let
      stripped = lib.trim line;
      # builtins.match returns the capture list, so take its head (null-guarded).
      matched = builtins.match ".*lib\\.neg\\.enabled \"([^\"]+)\".*" line;
    in
    if lib.hasPrefix "#" stripped || matched == null then null else builtins.head matched;

  scannedFlags = lib.unique (
    lib.concatMap (
      f: lib.filter (p: p != null) (map flagOf (lib.splitString "\n" (builtins.readFile f)))
    ) nixSources
  );

  flags = lib.unique scannedFlags;

  # Raw feature reads bypass parent gating; only features/ and profiles/ may
  # touch config.features.<flag>.enable directly.
  isPolicySource =
    f:
    lib.hasPrefix (toString ../modules/features + "/") (toString f)
    || lib.hasPrefix (toString ../modules/profiles + "/") (toString f);

  rawFlagOf =
    line:
    let
      stripped = lib.trim line;
      matched = builtins.match ".*config\\.features\\.[A-Za-z0-9_.]+\\.enable.*" line;
    in
    if lib.hasPrefix "#" stripped || matched == null then null else stripped;

  rawReads = lib.unique (
    lib.concatMap (
      f:
      if isPolicySource f then
        [ ]
      else
        lib.filter (line: line != null) (map rawFlagOf (lib.splitString "\n" (builtins.readFile f)))
    ) nixSources
  );

  # features.<path>.enable must exist as a declared option.
  resolves = p: lib.attrByPath (lib.splitString "." p ++ [ "enable" ]) null featuresOptions != null;

  unresolved = builtins.filter (p: !resolves p) flags;

  relation = import ./feature-requires.nix { inherit lib; };
  enabled = relation.enabled;

  relationPaths = lib.unique (
    lib.concatLists [
      (builtins.attrNames relation.requires)
      (lib.concatMap (p: [ p ] ++ relation.requires.${p}) (builtins.attrNames relation.requires))
      (builtins.attrNames relation.blockedBy)
      (lib.concatMap (p: [ p ] ++ relation.blockedBy.${p}) (builtins.attrNames relation.blockedBy))
    ]
  );
  relationUnresolved = builtins.filter (p: !resolves p) relationPaths;

  disabledFlags = {
    gui = {
      enable = false;
      qt.enable = true;
      vicinae.enable = true;
    };
    dev = {
      enable = false;
      ai.enable = true;
    };
    web = {
      enable = true;
      tools.enable = true;
    };
    devSpeed.enable = true;
    fun.enable = true;
    torrent.enable = true;
    security.agentSwitch.enable = false;
    system.rolloutWatch.enable = true;
    cli = {
      enable = true;
      yazi.enable = true;
    };
  };

  enabledFlags = lib.recursiveUpdate disabledFlags {
    gui.enable = true;
    dev.enable = true;
    devSpeed.enable = false;
    security.agentSwitch.enable = true;
  };

  speedFlags = lib.recursiveUpdate enabledFlags {
    devSpeed.enable = true;
    gui.pleamar.enable = true;
  };

  t = import ./test-suite.nix;
  inherit (t) check;

  checks = [
    (check (scannedFlags != [ ]) "flag scan found at least one lib.neg.enabled call")
    (check (unresolved == [ ]) (
      "every lib.neg.enabled path resolves to features.<path>.enable; unresolved: "
      + lib.concatStringsSep ", " unresolved
    ))
    (check (relationUnresolved == [ ]) (
      "every feature-requires path resolves to features.<path>.enable; unresolved: "
      + lib.concatStringsSep ", " relationUnresolved
    ))
    (check (rawReads == [ ]) (
      "direct config.features.<flag>.enable reads outside features/profiles; use lib.neg.enabled: "
      + lib.concatStringsSep "; " rawReads
    ))
    (check (!(enabled disabledFlags "gui.qt")) "child flag with disabled parent is not effective")
    (check (
      !(enabled disabledFlags "gui.vicinae")
    ) "cross assertion pair is effective through the parent")
    (check (!(enabled disabledFlags "dev.ai")) "nested dev flag is gated by dev")
    (check (!(enabled disabledFlags "web.tools")) "devSpeed blocks web.tools")
    (check (!(enabled disabledFlags "fun")) "devSpeed blocks fun")
    (check (!(enabled disabledFlags "system.rolloutWatch")) "requires edge gates rolloutWatch")
    (check (enabled disabledFlags "cli.yazi") "child flag stays effective when its parent is on")
    (check (!(enabled disabledFlags "gui.missing")) "unknown flag path reads false")
    (check (enabled enabledFlags "gui.qt") "child flag is effective with parent on")
    (check (enabled enabledFlags "dev.ai") "nested dev flag is effective with parent on")
    (check (enabled enabledFlags "web.tools") "devSpeed off restores web.tools")
    (check (enabled enabledFlags "system.rolloutWatch") "requires edge passes with agentSwitch on")
    (check (!(enabled speedFlags "dev.ai")) "devSpeed blocks dev.ai with dev on")
    (check (!(enabled speedFlags "gui.qt")) "devSpeed blocks gui.qt with gui on")
    (check (!(enabled speedFlags "gui.pleamar")) "devSpeed blocks gui.pleamar with gui on")
    (check (!(enabled speedFlags "torrent")) "devSpeed blocks torrent")
    (check (enabled speedFlags "gui") "devSpeed keeps the gui parent effective")
  ];
in
t.suite checks
