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
#
# modules/core/neg.nix is scanned separately for the unqualified form
# (`enabled "gui.qt"`): that is where the predicate is defined and called, and a
# flat `mkBool` flag there has no `.enable` for it to read — `x.enable or false`
# swallows the type error into false, which is how features.gui.wallpaperVideo
# stayed impossible to enable while every call site looked correct.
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

  # Comments go first: this file's own header quotes `enabled "x"` in prose.
  negSource = ../modules/core/neg.nix;
  negCode = lib.concatMapStrings (line: "${builtins.head (lib.splitString "#" line)}\n") (
    lib.splitString "\n" (builtins.readFile negSource)
  );

  # Split on the call token rather than matching per line: the calls share lines
  # (`enabled "gui" && enabled "gui.qt" && …`) and a greedy builtins.match would
  # only ever see the last one.
  negFlags = lib.unique (
    lib.filter (p: p != null) (
      map (
        chunk:
        let
          matched = builtins.match "([^\"]+)\".*" chunk;
        in
        if matched == null then null else builtins.head matched
      ) (lib.drop 1 (lib.splitString "enabled \"" negCode))
    )
  );

  flags = lib.unique (scannedFlags ++ negFlags);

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
    # Guards the guard: renaming the local predicate would silently empty the
    # modules/core/neg.nix half of the scan.
    (check (negFlags != [ ]) "modules/core/neg.nix still calls enabled \"<path>\"")
    (check (unresolved == [ ]) (
      "every lib.neg.enabled path resolves to features.<path>.enable; unresolved: "
      + lib.concatStringsSep ", " unresolved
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
