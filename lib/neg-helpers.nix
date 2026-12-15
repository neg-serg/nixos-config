# Structural home-file helpers — pure functions with no config dependency.
# Single source of truth: flake/nixos.nix (specialArgs.neg) and
# flake/checks/ import this file instead of inlining or stubbing them.
rec {
  # Home files for the primary user, applied via nix-maid (users.users.neg.maid)

  # ── Live (writable, instantly-applied) sources ───────────────────────────
  # Absolute path of the working copy: pointing a home-file `source` here instead of at its
  # /nix/store copy makes the deployed link writable and turns "edit the repo" into
  # "deployed" — no rebuild/switch in the loop. Returned as a *string* on purpose: strings
  # carry no path context, so the file is not copied into the store and stays editable.
  # Deliberately the live host path, so a clone used for evaluation does not redirect them.
  liveRoot = "/etc/nixos";
  live = p: "${liveRoot}/${p}";

  mkHomeFiles = files: {
    users.users.neg.maid.file.home = files;
  };

  # Map `names` to home-file entries named `<destDir>/<name>`, `mkValue name` building each
  # value: single home for the listToAttrs block several modules open-coded.
  mkDirEntries =
    destDir: names: mkValue:
    builtins.listToAttrs (
      map (name: {
        name = "${destDir}/${name}";
        value = mkValue name;
      }) names
    );

  # Symlink variant: `<destDir>/<name>` → `<sourceDir>/<name>`.
  mkDirLinks =
    destDir: sourceDir: names:
    mkDirEntries destDir names (name: {
      source = "${sourceDir}/${name}";
    });

  # Sign an out-of-tree kernel module. nixpkgs concatenates the `<mod>.ko.cer` files written by
  # `modules_install` into modules.cer and exits 123 if one is missing, so packages whose
  # installPhase is a bare `install *.ko` get the certificate from kmodigest instead.
  # preFixup, not postInstall: asus-ec-sensors and snd-hdspe replace installPhase wholesale, so
  # a postInstall hook never runs. `chmod u+w` first: they install -m444, and kmodigest then
  # writes only the `.cer` and exits 0 with the module unsigned.
  # Strip DWARF before signing: DW_AT_comp_dir would pull ~500 MiB of linux-<ver>-dev into the
  # closure, and the ELF must not be rewritten afterwards (the signature sits at the tail).
  # `dontStrip` keeps it there: otherwise fixupPhase strips it back off (63370 -> 63136 bytes).
  signKernelModule =
    pkgs: pkg:
    pkg.overrideAttrs (old: {
      dontStrip = true;
      preFixup = (old.preFixup or "") + ''
        while IFS= read -r -d "" ko; do
          chmod u+w "$ko"
          # Drop DWARF before signing so the kernel build dir stops being a
          # store reference (see above); symbols stay, only .debug_* goes.
          ${pkgs.binutils}/bin/objcopy --strip-debug "$ko"
          ${pkgs.kmodigest}/bin/kmodigest "$ko"
        done < <(find "$out" -name '*.ko' -print0)
      '';
    });

  # Suffix test, shared by importDir and tree.
  hasSuffix =
    suf: s:
    let
      sLen = builtins.stringLength s;
      sufLen = builtins.stringLength suf;
    in
    sLen >= sufLen && builtins.substring (sLen - sufLen) sufLen s == suf;

  # Import modules from a directory — replacement for the readDir/attrNames/filter/map
  # pipeline copied into every auto-importing default.nix:
  #   importDir { dir = ./.; }                      # flat *.nix files
  #   importDir { dir = ./.; includeDirs = true; }  # + module subdirectories
  # default.nix is always dropped (it is the importer itself); with includeDirs a subdirectory
  # is imported only when it carries its own default.nix, so data dirs are skipped.
  importDir =
    {
      dir,
      includeDirs ? false,
      exclude ? [ ],
      # Entry name -> bool (directories by plain name, files with the extension).
      # modules/default.nix passes domainFilter here, so a domain is dropped by NAME.
      nameFilter ? (_: true),
    }:
    let
      entries = builtins.readDir dir;
      isModuleDir =
        name: entries.${name} == "directory" && builtins.pathExists (dir + "/${name}/default.nix");
      isModuleFile = name: entries.${name} != "directory" && hasSuffix ".nix" name;
      keep =
        name:
        name != "default.nix"
        && !(builtins.elem name exclude)
        && nameFilter name
        && (if includeDirs then isModuleDir name || isModuleFile name else isModuleFile name);
    in
    builtins.map (name: dir + "/${name}") (builtins.filter keep (builtins.attrNames entries));

  # importDomain DIR — the body of a per-domain aggregator: import every
  # *.nix file and every module subdirectory of DIR.
  #   { neg, ... }: neg.importDomain ./.
  importDomain = dir: {
    imports = importDir {
      inherit dir;
      includeDirs = true;
    };
  };

  # tree { dir, extensions ? [ ".nix" ] } — the same directory as an attr set keyed by short
  # names: the by-name half of the path story (importDir is the import-list half), so callers
  # address a file by name instead of counting `../..` segments.
  # Conventions (import-tree/haumea rules): a directory recurses and its default.nix becomes
  # that directory's `.default`, never its whole value, so siblings stay reachable; entries
  # starting with "_" or "." are skipped; the matching extension is stripped from the key
  # (with "any", the last one) and an unlisted one is kept verbatim; if two entries want the
  # same key, both keep their full names, so nothing is silently shadowed.
  tree =
    {
      dir,
      # [ ".nix" ] by default; "any" takes every regular file (data trees:
      # files/, secrets/) and strips whatever extension the name carries.
      extensions ? [ ".nix" ],
    }:
    let
      entries = builtins.readDir dir;
      anyExt = extensions == "any";
      private = name: builtins.substring 0 1 name == "_" || builtins.substring 0 1 name == ".";
      # Everything before the last dot: "config.kdl" → "config",
      # "untangle-1.2.1.tar.gz" → "untangle-1.2.1.tar", "Modelfile" → unchanged.
      stripLastExt =
        name:
        let
          hit = builtins.match "(.*)\\.[^.]*" name;
        in
        if hit == null then name else builtins.head hit;
      # Longest matching extension wins, so [ ".nix" ".tar.gz" ] stays sane.
      stripMatchingExt =
        name:
        let
          hits = builtins.filter (ext: hasSuffix ext name) extensions;
        in
        if hits == [ ] then
          name
        else
          let
            ext = builtins.foldl' (
              a: b: if builtins.stringLength b > builtins.stringLength a then b else a
            ) (builtins.head hits) hits;
          in
          builtins.substring 0 (builtins.stringLength name - builtins.stringLength ext) name;
      stripExt = if anyExt then stripLastExt else stripMatchingExt;
      node =
        name:
        let
          path = dir + "/${name}";
        in
        if entries.${name} != "directory" then
          path
        else
          let
            # A directory that carries default.nix keeps BOTH: the entry (`.foo.default`) and
            # its children (`.foo.bar`). Making the default the whole value would hide siblings.
            hasDefault = builtins.pathExists (path + "/default.nix");
            sub = tree {
              dir = path;
              inherit extensions;
            };
          in
          if sub == { } && !hasDefault then
            null
          else
            (if hasDefault then { default = path + "/default.nix"; } else { }) // sub;
      keep =
        name:
        !(private name)
        && name != "default.nix"
        && (
          entries.${name} == "directory"
          || (if anyExt then true else builtins.any (ext: hasSuffix ext name) extensions)
        );
      keyed = builtins.map (name: {
        inherit name;
        key = stripExt name;
        value = node name;
      }) (builtins.filter keep (builtins.attrNames entries));
      # Two entries may want the same key (x.nix + x.sh with extensions = "any", or a file
      # next to a directory of the same name). Both keep their full names instead: nothing is
      # dropped and the caller gets "nothing named 'x'" plus the real keys in the error.
      duplicated = key: builtins.length (builtins.filter (e: e.key == key) keyed) > 1;
    in
    builtins.listToAttrs (
      builtins.filter (entry: entry.value != null) (
        builtins.map (e: {
          name = if duplicated e.key then e.name else e.key;
          inherit (e) value;
        }) keyed
      )
    );

  # systemdUser LIB — the per-user unit helpers (lib/systemd-user.nix) as a factory, resolved
  # here so a top-level `let` needs no relative import and no `config`, which does not exist
  # while a module is collected (using config.lib.neg.systemdUser there is infinite recursion).
  systemdUser = lib: import ./systemd-user.nix { inherit lib; };

  # mkJackApp { lib, pkgs, pipewire, mkUserService } — the PipeWire/JACK unit shapes (port
  # watcher, pw-jack launcher) from lib/jack-app.nix. Takes mkUserService as an argument
  # instead of importing systemd-user.nix twice, so both share one unit policy; the
  # config-bound closure is assembled in modules/hardware/audio/pipewire.nix.
  mkJackApp = args: import ./jack-app.nix args;

  # rooted ROOT — the root-anchored resolver for call sites without `config` (a top-level
  # `let`, a host module, a package): `neg.rooted repoRoot` answers with the config.lib.neg
  # vocabulary but needs nothing from the module system.
  # `tree` / `find` take a repo-relative *string* here (`r.tree { dir = "files"; }`) or a path.
  rooted =
    root:
    let
      path = p: root + ("/" + p);
      # A path is used as-is; a string is resolved against the root.
      asDir = dir: if builtins.isPath dir then dir else path dir;
      treeOf =
        {
          dir,
          extensions ? [ ".nix" ],
        }:
        tree {
          dir = asDir dir;
          inherit extensions;
        };
      findIn = find; # alias: a local `find` would shadow the rec-set one
    in
    {
      inherit path treeOf;
      tree = treeOf;
      pathExists = p: builtins.pathExists (path p);
      readFile = p: builtins.readFile (path p);
      find = dir: name: findIn (treeOf { inherit dir; }) name;
    };

  # leaves TREE — flatten it to [{ name = <last key>; path = [ <keys> … ]; value = <path>; }],
  # the index `find` searches. `path` is the full key chain, so an error can say where it was.
  leaves =
    t:
    builtins.concatLists (
      builtins.map (
        name:
        let
          value = t.${name};
        in
        if builtins.isAttrs value then
          builtins.map (leaf: leaf // { path = [ name ] ++ leaf.path; }) (leaves value)
        else
          [
            {
              inherit name value;
              path = [ name ];
            }
          ]
      ) (builtins.attrNames t)
    );

  # find TREE "name" — resolve a short name (last key segment, with or without ".nix") to its
  # path. A miss and an ambiguity are eval errors printing the candidates:
  #
  #   import (find libTree "systemd-user") { inherit lib; }
  find =
    t: name:
    let
      # "systemd-user" and "systemd-user.nix" both resolve: the key drops ".nix", the caller
      # usually types the file name.
      hits = builtins.filter (
        leaf: leaf.name == name || leaf.name == "${name}.nix" || "${leaf.name}.nix" == name
      ) (leaves t);
      at = leaf: "${builtins.concatStringsSep "." leaf.path} → ${toString leaf.value}";
    in
    if builtins.length hits == 1 then
      (builtins.head hits).value
    else if hits == [ ] then
      throw "neg.find: nothing named '${name}' here (top level: ${builtins.concatStringsSep ", " (builtins.attrNames t)})"
    else
      throw "neg.find: '${name}' matches ${toString (builtins.length hits)} entries — ${builtins.concatStringsSep ", " (map at hits)}";

  # fzf parses FZF_*_OPTS as its own CLI options and treats a '#' starting a token (after
  # whitespace, outside quotes) as a comment, silently dropping the rest with no error. Guard
  # so an inline '# ...' comment fails evaluation (regression: 5cd4942a shipped one).
  hasFzfHashComment =
    s:
    let
      # Drop single/double-quoted spans — fzf treats '#' inside quotes literally.
      stripQuoted =
        s':
        let
          len = builtins.stringLength s';
          go =
            i: inQ: acc:
            if i >= len then
              acc
            else
              let
                c = builtins.substring i 1 s';
              in
              if inQ != null then
                if c == inQ then go (i + 1) null acc else go (i + 1) inQ acc
              else if c == "'" || c == "\"" then
                go (i + 1) c acc
              else
                go (i + 1) null (acc ++ [ c ]);
        in
        builtins.concatStringsSep "" (go 0 null [ ]);
    in
    builtins.match "#.*" s != null || builtins.match ".*[[:space:]]#.*" (stripQuoted s) != null;

  guardFzfOpts =
    name: value:
    if hasFzfHashComment value then
      throw "environment.variables.${name}: contains a standalone '#' token — fzf treats it as a comment and silently drops everything after it (colors, binds). Remove the inline comment."
    else
      value;

  # Russian-layout hotkey table + generators: single source of truth for duplicate binds
  # (see lib/ru-keys.nix).
  ruKeys = import ./ru-keys.nix;
}
