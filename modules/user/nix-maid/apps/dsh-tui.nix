{
  config,
  lib,
  pkgs,
  inputs,
  neg,
  repoRoot,
  ...
}:
let
  inherit (config.lib.neg) mainUser homeDir systemdUser;

  # The neg look for the TUI: the built-in palettes are upstream themes
  # (graphite/pastel/cobalt/...), none of them the muted navy/teal/violet the
  # rest of the system uses (files/shell/theme/v1/kitty.conf). dsh-TUI
  # discovers user themes as ~/.dsh-tui/themes/<name>.json (the file name is the
  # theme name) and persists the choice in ~/.dsh-tui/theme.json; the caretaker
  # below copies this file and seeds that preference.
  # The packaging and the profile data both live in `github:neg-serg/dsh-app`
  # (`package.nix`, `tui/`); this module is the host side — the units, the
  # activation and the two third-party plugin forks the roster receives.
  dshApp = inputs.dsh-app;
  # SEC-002: exact registry versions instead of following npm `latest`. Bump a
  # pin only after reviewing the release and its integrity; the host patches the
  # external caretaker below and fails evaluation if that contract changes.
  pinnedPluginVersions = {
    dshTui = "0.22.1";
    dshFreeSearch = "1.6.4";
    dshFindPlugin = "0.4.0";
  };
  themeJson = dshApp + "/tui/themes/neg.json";

  # The tui profile's caretaker. It keeps the profile on the installed harness:
  # installs/pins the dsh-TUI plugin, keeps dsh-free-search and
  # dsh-find-plugin, removes a
  # leftover @deepseek-ai store link (dsh's own profile module fallback owns
  # that tree and cannot write through the read-only link), grants the harness's
  # exact-version exemptions when the TUI bundle's retired 0.1.5 rows trip the
  # install compatibility check, prunes the retired workflow row from the
  # installed liangshen preset, rewrites the profile's patch layer, seeds the
  # repo-local plugin copies, and seeds the neg theme plus the `en` default
  # language. The profile itself is created by hand once (see the
  # `[ -d "$PROFILE_DIR" ] || exit 0` guard).
  # The plugin roster, its loader rows, the seed list and the search rows live
  # in `tui/roster.nix`; the agent-preset declarations (0.2.0 registry rows:
  # .agent-presets directories are dead) live in `tui/presets.nix`.
  # The plugin source lives in its own flake (the `dsh-plugins` input): its
  # packages are the store paths the roster seeds and pins as `file:` deps.
  dshPlugins = inputs.dsh-plugins.packages.${pkgs.stdenv.hostPlatform.system};
  roster = import (dshApp + "/tui/roster.nix") {
    inherit lib homeDir dshPlugins;
    # The two forks of truelove-dreamer's packages stay in this tree (they are
    # not ours to republish); everything else comes from `dsh-plugins`.
    localForks = {
      dsh-plugin-recall = ./dsh-plugin-recall;
      dsh-plugin-vetting = ./dsh-plugin-vetting;
    };
  };
  presets = import (dshApp + "/tui/presets.nix") { inherit pkgs; };

  # The profile ships `cordis.patch.yml` as an empty list; rows must replace
  # that `[]` (a second YAML root node is a parse error). The caretaker rewrites
  # the header comments plus its own rows, so a hand-edited or half-written file
  # heals on the next run. dsh-patch's `tui-preset` owns that rewrite and
  # `liangshen-prune` drops the bundle's dead 0.1.x workflow-provider row (the
  # harness's static compatibility preflight denies it and with it the preset).
  dshPatch = lib.getExe pkgs.neg.dsh-patch;

  # One-time XDG relocation of ~/.dsh / ~/.dsh-tui (idempotent; the caretaker
  # calls it on every run and leaves compatibility symlinks behind).
  xdgMigrate = pkgs.writeShellScript "dsh-xdg-migrate" (
    builtins.readFile (dshApp + "/tui/xdg-migrate.sh")
  );

  # The agent-plane plugins the neg preset declares by name (rows live in
  # `tui/presets.nix`). Seeded like the roster ones, so they need the same
  # dependency ownership below.
  advisorDir = dshPlugins.dsh-advisor;
  categoryDir = dshPlugins.dsh-category-skill-reminder;
  ttsrDir = dshPlugins.dsh-ttsr;

  # Profile dependencies for every store-seeded plugin (`file:` from the store).
  #
  # The caretaker mounts these packages by name, but a package that is only
  # *copied* into node_modules is not a dependency: pnpm's hoisted-linker
  # reconciliation parks everything it does not own on every install — and this
  # script itself installs dsh-tui, dsh-free-search and dsh-find-plugin. That
  # window is a dead boot: 2026-11-12 a single `dsh plugin add` parked 36
  # entries and the next start printed "29 entries did not activate ... failed
  # to import", with every one of these plugins inert until the next switch.
  # A `file:` dependency is the package copied into node_modules as a real
  # directory pnpm then owns, so reconciliation leaves it alone. Real
  # directories, not `link:` symlinks: the harness resolves the plugins'
  # `@deepseek-ai/*` peers by the importing layer, and a module under a linked
  # store root loses that fallback (14 plugins importing `dsh-llm`/`dsh-tools`
  # died with `failed to import` in the link: experiment).
  # The spec pins a store path, which moves with every rebuild, so the caretaker
  # re-checks it on each run (see `PLUGIN_DEPS` in `tui/ensure.sh`).
  seededDeps = builtins.toJSON (
    map (p: {
      name = p.name;
      spec = "file:${p.path}";
    }) roster.plugins
    ++ [
      {
        name = "dsh-advisor";
        spec = "file:${advisorDir}";
      }
      {
        name = "dsh-category-skill-reminder";
        spec = "file:${categoryDir}";
      }
      {
        name = "dsh-ttsr";
        spec = "file:${ttsrDir}";
      }
    ]
  );

  pinExactlyOnce =
    label: from: to: text:
    let
      parts = lib.splitString from text;
    in
    if builtins.length parts == 2 then
      builtins.concatStringsSep to parts
    else
      throw "dsh-tui: ${label} contract changed in dsh-app/tui/ensure.sh; review the SEC-002 pins";

  pinRegistryPlugins =
    text:
    lib.foldl' (source: item: pinExactlyOnce item.label item.from item.to source) text [
      {
        label = "dsh-tui latest lookup";
        from = ''TUI_WANT="$(registry_version '@deepseek-harness-tui%2Fdsh-tui')"'';
        to = ''TUI_WANT="${pinnedPluginVersions.dshTui}"'';
      }
      {
        label = "dsh-tui install spec";
        from = ''install_profile_plugin "@deepseek-harness-tui/dsh-tui@^$TUI_WANT"'';
        to = ''install_profile_plugin "@deepseek-harness-tui/dsh-tui@${pinnedPluginVersions.dshTui}"'';
      }
      {
        label = "dsh-free-search latest lookup";
        from = ''FS_WANT="$(registry_version dsh-free-search)"'';
        to = ''FS_WANT="${pinnedPluginVersions.dshFreeSearch}"'';
      }
      {
        label = "dsh-free-search install spec";
        from = ''install_profile_plugin "dsh-free-search@^$FS_WANT"'';
        to = ''install_profile_plugin "dsh-free-search@${pinnedPluginVersions.dshFreeSearch}"'';
      }
      {
        label = "dsh-find-plugin latest lookup";
        from = ''FP_WANT="$(registry_version dsh-find-plugin)"'';
        to = ''FP_WANT="${pinnedPluginVersions.dshFindPlugin}"'';
      }
      {
        label = "dsh-find-plugin install spec";
        from = ''install_profile_plugin "dsh-find-plugin@^$FP_WANT"'';
        to = ''install_profile_plugin "dsh-find-plugin@${pinnedPluginVersions.dshFindPlugin}"'';
      }
      {
        # Activation runs before /run/current-system flips: resolving dsh there
        # measures the outgoing runtime, then stamps the caretaker fingerprint
        # so the new runtime's exemptions never run (seen on 0.2.0 -> 0.4.0).
        label = "activation-time dsh binary";
        from = "export PATH=/run/current-system/sw/bin:$PATH";
        to = "export PATH=${pkgs.neg.dsh}/bin:/run/current-system/sw/bin:$PATH";
      }
    ];

  # Subagent model selection, host policy: which routes a delegation tool may
  # hand to a child agent. The TUI bundle mounts the Host seat
  # (`dsh-tui-subagent-model-selection-settings`) with the schema defaults,
  # `enabled: false` plus an empty allowlist, and the neg preset's
  # `modelSelectionSettings` row then stays inert: no `provider`/`model`/
  # `reasoning_effort` fields and no `list_subagent_models` tool. Turning the
  # seat on here is what lets an orchestrator delegate to other models at all.
  #
  # The list is an exact provider/model allowlist validated by the plugin
  # (duplicates and empty ids throw at mount, `enabled` with an empty list
  # throws when a session samples it). Every route must exist in the roster
  # above; the provider ids are the roster's keys (`google`, not `gemini`).
  # The override targets a bundle row id, and a patch entry that matches no row
  # is ignored silently, so after a dsh upgrade check that a new session still
  # offers `list_subagent_models` before trusting the delegation setup.
  #
  # Rows appended after roster.rows continue its YAML sequence, so their indent is
  # sampled from `roster.rows` instead of hardcoded: Nix strips the common prefix of
  # an indented string, and a mixed-indent sequence fails the patch rewrite at login.
  rowIndentOf = line: builtins.stringLength (builtins.head (builtins.match "( *)- .*" line));
  rosterRowIndents = map rowIndentOf (
    lib.filter (l: builtins.match " *- .*" l != null) (lib.splitString "\n" roster.rows)
  );
  rosterIndent = lib.concatStrings (lib.genList (_: " ") (lib.foldl' lib.min 999 rosterRowIndents));

  subagentModelRows =
    let
      rows = [
        "# Host-owned subagent model selection for the neg preset."
        "- id: dsh-tui-subagent-model-selection-settings"
        "  config:"
        "    enabled: true"
        "    allowedModels:"
        "      # Cheap default worker; the deployment default model too."
        "      - provider: deepseek-official"
        "        model: deepseek-flash"
        "      # Membership quota, 1M context: the flagship route for a child"
        "      # that needs more than 256k."
        "      - provider: kimi"
        "        model: k3.1-pro"
        "      # Everyday coding tier on the same membership quota."
        "      - provider: kimi"
        "        model: k3.2-flash"
        "      # Free tiers: no per-token cost, rate limited."
        "      - provider: google"
        "        model: gemini-3.6-flash"
        "      - provider: zai"
        "        model: glm-4.7-flash"
        "      # Local routes: no quota and no network, the cheapest workers."
        "      - provider: ollama"
        "        model: qwen3.8:27b"
        "      - provider: llama-swap"
        "        model: inkling-2-mini"
      ];
    in
    lib.concatStringsSep "\n" (map (line: rosterIndent + line) rows);

  # Related project checkouts for shared workspace-write grants. Derived from
  # `.tack/pins.toml` (own GitHub pins map to standard dev checkout roots; `git+file:`
  # pins carry their checkout path) plus nvim-config, which AGENTS.md documents as a
  # live checkout that is deliberately not a pin. Existence and physical-path checks
  # run in the plugin at runtime, so pure evaluation never reads outside this tree.
  pinsToml = builtins.fromTOML ((neg.rooted repoRoot).readFile ".tack/pins.toml");
  checkoutRoots = [
    "${homeDir}/.local/src"
    "${homeDir}/src"
    "${homeDir}/src/@main/@projects"
    "${homeDir}/src/@main"
  ];
  pinCheckoutCandidates = lib.flatten (
    lib.mapAttrsToList (
      _: spec:
      let
        url = spec.url or "";
        repo = lib.removeSuffix ".git" (lib.last (lib.splitString "/" url));
        isOwnGithub =
          lib.hasPrefix "git+https://github.com/neg-serg/" url
          || lib.hasPrefix "git+ssh://git@github.com/neg-serg/" url
          || lib.hasPrefix "github:neg-serg/" url;
      in
      if lib.hasPrefix "git+file://" url then
        [ (lib.removePrefix "git+file://" url) ]
      else if isOwnGithub && repo != "" then
        map (root: "${root}/${repo}") checkoutRoots
      else
        [ ]
    ) (pinsToml.inputs or { })
  );
  workspaceRootDirs = lib.unique (
    [ "/etc/nixos" ] ++ pinCheckoutCandidates ++ [ "${homeDir}/.local/src/nvim-config" ]
  );
  workspaceRootsPlugin = ./dsh-workspace-roots.mjs;
  workspaceRootsRows =
    let
      rows = [
        "# Shared project group for environment-directory grants. The neg-workspace-roots"
        "# sidecar merges these into environment resources of workspaces rooted in this"
        "# group; dsh-session-environment then grants workspace-write under them (and"
        "# names them to the model) without changing cwd or approval policy. Missing"
        "# directories are skipped at runtime, so unrelated workspaces stay confined."
        "- insert:"
        "    - id: neg-workspace-roots"
        "      name: ./dsh-workspace-roots.mjs"
        "      config:"
        "        directories:"
      ]
      ++ map (dir: "          - ${builtins.toJSON dir}") workspaceRootDirs;
    in
    lib.concatStringsSep "\n" (map (line: rosterIndent + line) rows);

  # Place the sidecar right after ensure.sh defines PROFILE_DIR and before it rewrites
  # cordis.patch.yml, so HMR never sees the inserted row before its module is on disk.
  # Single-match check fails evaluation if upstream ensure.sh moves the anchor.
  insertWorkspaceRootsSidecar =
    text:
    let
      anchor = ''PROFILE_DIR="${homeDir}/.dsh/profiles/tui"'';
      parts = lib.splitString anchor text;
      replacement = ''
        ${anchor}
        # Host-owned sidecar for neg-workspace-roots (installed beside cordis.patch.yml).
        if [ -d "$PROFILE_DIR" ]; then
          install -m 0644 ${workspaceRootsPlugin} "$PROFILE_DIR/.dsh-workspace-roots.mjs.tmp"
          mv -f "$PROFILE_DIR/.dsh-workspace-roots.mjs.tmp" "$PROFILE_DIR/dsh-workspace-roots.mjs"
        fi'';
    in
    if builtins.length parts == 2 then
      builtins.concatStringsSep replacement parts
    else
      throw "dsh-tui: PROFILE_DIR anchor not unique in dsh-app/tui/ensure.sh; review the workspace-roots sidecar";

  ensureTui = pkgs.writeShellScript "dsh-tui-ensure" (
    insertWorkspaceRootsSidecar (
      pinRegistryPlugins (
        builtins.readFile (
          pkgs.replaceVars (dshApp + "/tui/ensure.sh") {
            advisor = advisorDir;
            categoryPlugin = categoryDir;
            ttsr = ttsrDir;
            inherit dshPatch;
            themeJson = pkgs.copyPathToStore themeJson;
            inherit homeDir;
            inherit xdgMigrate;
            pluginSeeds = roster.seeds;
            pluginRows = lib.escapeShellArg (roster.rows + subagentModelRows + "\n" + workspaceRootsRows);
            searchRows = lib.escapeShellArg roster.searchRows;
            llmRows = lib.escapeShellArg roster.llmRows;
            pluginDeps = lib.escapeShellArg seededDeps;
            presetData = presets.json;
          }
        )
      )
    )
  );

  # Activation-time guard around the caretaker. The script above rewrites the
  # profile layer, re-seeds the plugins and re-copies the theme on every run —
  # all of that is fully determined by its store path, so a rebuild that did not
  # move any of those inputs has nothing to redo. The three registry packages are
  # pinned above; their former `latest` lookups and caret install specs are
  # replaced below, and evaluation fails if the external contract moves.
  #
  # So the activation runs the caretaker only when the script (or the XDG
  # migrator) actually changed, recording the fingerprint after a successful
  # run; everything declarative is covered by that fingerprint, including the
  # roster rows, the preset data and the theme. The login oneshot and daily timer
  # still repair the profile, but they do not advance plugin versions.
  ensureTuiConditional = pkgs.writeShellScript "dsh-tui-ensure-conditional" ''
    set -eu
    stamp="$HOME/.local/state/dsh-tui-ensure.stamp"
    current=${lib.escapeShellArg "${ensureTui}:${xdgMigrate}"}
    if [ "$(cat "$stamp" 2> /dev/null || true)" = "$current" ]; then
      exit 0
    fi
    ${ensureTui}
    mkdir -p "$(dirname "$stamp")"
    printf '%s\n' "$current" > "$stamp"
  '';
in
{
  # The profile caretaker runs as the user (it writes the profile's files) and
  # before the terminal UI starts. The activation half is gated on the
  # fingerprint above; the full caretaker still runs at login and daily with the
  # pinned plugin versions.
  system.activationScripts.dshTuiEnsure = systemdUser.mkUserActivation {
    inherit pkgs;
    user = mainUser;
    home = homeDir;
    script = ensureTuiConditional;
  };

  # Two halves of the caretaker. The default-wanted unit is what the user
  # switch starts on an activation (and on login): it uses the conditional
  # wrapper, so an unchanged profile costs a stamp check (~4 ms) instead of
  # the full ensure. The unconditional ensureTui stays available as
  # dsh-tui-refresh for the daily timer and for manual
  # `systemctl --user start dsh-tui-refresh`: it repairs the profile without
  # advancing the pinned plugin versions.
  systemd.user.services.dsh-tui-ensure = systemdUser.mkUserOneshot {
    description = "dsh-TUI — apply the tui profile when its inputs changed";
    script = ensureTuiConditional;
    after = [ "network.target" ];
  };

  systemd.user.services.dsh-tui-refresh = systemdUser.mkUserService {
    presets = [ "oneshot" ];
    description = "dsh-TUI — full profile refresh with pinned plugins";
    serviceConfig.ExecStart = ensureTui;
    after = [ "network.target" ];
  };

  # Profile repairs do not belong on the activation's critical path: the
  # activation skips the caretaker when its inputs are unchanged, and this timer
  # repairs a machine that is rarely re-logged. It does not advance the pinned
  # plugin versions. No catch-up runs: a missed day is not worth a burst of
  # installs at login.
  imports = [
    # The timer fires dsh-tui-refresh, a service declared above; mkUserTimer
    # emits top-level `systemd.user.*` keys, so it joins as an inline module.
    {
      config = (neg.systemdUser lib).mkUserTimer {
        name = "dsh-tui-ensure";
        timerDescription = "Timer: repair the dsh-TUI profile with pinned plugins";
        unit = "dsh-tui-refresh.service";
        service = false;
        onCalendar = "daily";
      };
    }
  ];

  # Manual entry point: `systemctl --user start dsh-xdg-migrate`. The caretaker
  # already runs the same script on every rebuild/login; this unit is for
  # running it on demand (and for `--dry-run` via the plain script path).
  systemd.user.services.dsh-xdg-migrate = systemdUser.mkUserOneshot {
    description = "dsh — relocate ~/.dsh and ~/.dsh-tui into XDG directories";
    script = xdgMigrate;
  };

  # The neg theme for the TUI is seeded from the repo by the caretaker; the
  # preference file (~/.dsh-tui/theme.json) is the user's, so it is only written
  # while unset.
}
