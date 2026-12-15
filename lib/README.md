# Lib

Custom Nix library files, imported via `specialArgs.opts` / `lib/opts.nix` and direct imports.

## Files

- `opts.nix` — option helpers (`mkOpt`, `mkBoolOpt`, `mkStrOpt`, …); consumed via `opts` specialArg
  (see `flake/nixos.nix`) and directly by modules.
- `neg-helpers.nix` — structural helpers: the home-file helper (`mkHomeFiles`), `importDir`
  (directory auto-import for every module aggregator, with `nameFilter` for dropping entries by
  name) and the by-name resolver `tree` / `leaves` / `find`; `systemdUser` closes `systemd-user.nix`
  over a given `lib`, `mkJackApp` closes `jack-app.nix` over it plus `pkgs`/`mkUserService`. Single
  source for `specialArgs.neg` (flake/nixos.nix) and `flake/checks/`; also re-exports `ruKeys` from
  `ru-keys.nix`.
- `systemd-user.nix` — systemd unit helpers: `mkUnitFromPresets` plus the module-shaped
  `mkUserService` / `mkUserOneshot` / `mkUserActivation`, and the timer factories `mkTimer` (system
  units) / `mkUserTimer` (user units), each pairing a timer with its oneshot service; the legacy
  `mkSimple*` helpers were removed. The `presets` table holds both scheduling keys
  (`after`/`wants`/`requires`/`bindsTo`/`partOf`/`wantedBy`) and a `service` attrset
  (`Restart`/`RestartSec`/`Type`): `defaultWanted`, `restartOnFailure`, `oneshot`,
  `graphicalSession`, `graphicalWanted`, `audioGraph` (client of the running PipeWire graph — after
  `pipewire` + `wireplumber`). Preset service keys are merged under the caller's own `serviceConfig`
  (caller wins per key), so `presets = [ "restartOnFailure" ]` + `RestartSec = 3` keeps the shared
  policy while tuning the delay; a raw `Restart = "on-failure"` inside `systemd.user.services` is
  rejected by the `restart-preset` rule of the `guards` gate (`tooling/checks/devchecks/`).
- `jack-app.nix` — the two PipeWire/JACK unit shapes the audio stack repeats, built on
  `mkUserService`: `mkUnit` is the port *watcher* (poll `pw-link -o`, link the app's out ports into
  the `game-stereo` sink as soon as they appear — pipewire-jack never auto-connects and WirePlumber
  ignores JACK nodes, so without it the app is silently mute), `mkPwJackUnit` launches a standalone
  synth under `pw-jack`. Exposed as `config.lib.neg.jackApp`, assembled in
  `modules/hardware/audio/pipewire.nix` from the host's PipeWire package and `mkUserService`; the
  pure helper is `mkJackApp` in `neg-helpers.nix`.
- `test-suite.nix` — `check cond msg` + `suite checks`: the assertion harness every
  `lib/*-tests.nix` file shares (the `checks`/`failures`/`report` trio `mkOkCheck` consumes). A new
  suite is then imports + assertions only.
- `aliae.nix` — shell alias definitions (`alias`-style helpers for the user's shell); imports
  `package-checks.nix` to skip aliases whose packages are missing.
- `package-checks.nix` — package availability checks (`hasRg`, `hasNmap`, `hasCurl`, …) for the
  alias generators.
- `fzf-opts-tests.nix` — eval-only assertions over `neg-helpers.nix`'s `hasFzfHashComment`. The
  `fzf-opts-guard` check that ran it was deleted on 2026-12-06: the `fzf-opts` check parses the real
  trantor values with the real fzf, which is the failure the predicate describes.
- `ru-keys.nix` — single source of truth for the RU-layout hotkey problem: latin key → the char the
  ru layout produces, and every per-app duplicate bind is generated from this table. Exposed as
  `neg.ruKeys`; mechanics in `ru-keys.nix`.
- `neg-helpers-tests.nix` — eval-only assertions over `tree` / `leaves` / `find` and `importDir`'s
  `nameFilter` (extension stripping, `default.nix` addressing its own directory, `_`-prefixed
  entries being skipped, a miss aborting evaluation); wired into `flake/checks/neg-tree-guard.nix`
  as `neg-tree-guard`.
- `ru-keys-tests.nix` — eval-only assertions over `ru-keys.nix` (neovim langmap golden, table
  parity); wired into `flake/checks/ru-keys.nix` as the `ru-keys` check.
- `feature-requires.nix` — feature dependency data and the effective-flag resolver used by
  `config.lib.neg.enabled`: path ancestors with `.enable` are enforced automatically, plus the
  cross-namespace `requires` and `blockedBy` edges (e.g. `system.rolloutWatch` →
  `security.agentSwitch`, `devSpeed` blockers).
- `feature-flags-tests.nix` — scans `modules/` + `hosts/` for `lib.neg.enabled "<path>"` and asserts
  every path resolves to a declared `features.<path>.enable` option (a typo or a missing `.enable`
  silently reads false), rejects raw `config.features.<flag>.enable` reads outside
  `modules/features/` and `modules/profiles/`, and exercises the effective-flag resolver; wired into
  `flake/checks/feature-flags.nix` as the `feature-flags` check against the feature option tree
  evaluated with `modules/core` + `modules/features`.
- `disabled-modules-tests.nix` — eval-only guard over `modules/system/disabled-modules.nix`: every
  active entry must resolve under the pinned `nixos/modules` (the module system silently ignores a
  path that matches no module key) and no entry may appear twice; wired into
  `flake/checks/disabled-modules.nix` as the `disabled-modules` check.
- `caches.nix` — shared binary-cache `trusted-public-keys` (official cache plus community mirrors);
  imported by `modules/nix/settings.nix`.
- `python-packages.nix` — shared Python package list; single source for the system Python env
  (`modules/dev/python/pkgs.nix`) and the Python devshell (`flake/devshells/python.nix`).

Runtime helpers (`mkHomeFiles`, `path`, `pathExists`, `enabled`, …) live on `config.lib.neg`
(defined in `flake/nixos.nix` specialArgs + exposed via `modules/core/neg.nix`), not under `lib/`.
Domain modules extend `config.lib.neg` with their own predicates (`web` in
`modules/user/nix-maid/web/defaults.nix`, `wifiEnabled` in `modules/system/net/wifi.nix`, `jackApp`
in `modules/hardware/audio/pipewire.nix`); `modules/core/neg.nix` carries only cross-domain helpers
and the effective `enabled`.

## Repo-root file references

To reference a file by its repo-root-relative path instead of fragile `../../../` chains, use
`config.lib.neg.path` in any module:

```nix
{ config, ... }:
{
  environment.etc."foo/bar".source = config.lib.neg.path "files/foo/bar";
}
```

- `path "files/gui/vicinae-theme.toml"` → a real path to that file (resolved against
  `options.neg.repoRoot`, a path literal injected via specialArgs from `flake/nixos.nix`). Because
  the result is a path (not a string), Nix copies the file into the store and tracks it as a closure
  dependency — the same behavior as the old relative `./../../` references. Do not replace `path`
  with a plain string: strings are not added to derivation closures and their files can be
  garbage-collected.
- `pathExists "…"` — like `builtins.pathExists`, but repo-root-relative (no error when missing); use
  it for optional files.
- Use `path` for **repo-root** targets only (`files/`, `secrets/`, `lib/`, `overlays/…`). Sibling
  imports within one area (e.g. `../scripts/`) stay relative.
- Derivation `src` in `mkDerivation` must remain a real path (string breaks input tracking); keep
  `src = ./relative/…` there.

### By name, not by path

`neg.tree` + `neg.find` take the counting out of references: a directory is exposed as an attribute
set keyed by short names, so a file is addressed by its name alone.

```nix
{ config, neg, ... }:
let
  libTree = neg.tree { dir = config.lib.neg.path "lib"; };
in
{
  systemdUser = import (neg.find libTree "systemd-user") { inherit lib; };
}
```

Conventions, identical for every tree (borrowed from import-tree / haumea):

- a directory recurses and its `default.nix` shows up as that directory's `.default` (not as the
  whole value, so sibling modules stay reachable next to it);
- entries starting with `_` or `.` are skipped (private data, hidden files);
- the matching extension is stripped from the key (`systemd-user.nix` → `systemd-user`), so `find`
  accepts the name with or without `.nix`. Nothing is camel-cased: a non-`.nix` file keeps its
  dashes, so address it as `t."hdr-auto-switch"` (that is what makes the mapping predictable);
- `find` throws on a missing or ambiguous name and prints the candidates, so a mistake is a one-line
  fix instead of a grep.

`importDir` gained `nameFilter` for the same purpose: `modules/default.nix` drops whole domains by
name and no longer lists a single path.

```nix
imports = neg.importDir { dir = ./.; includeDirs = true; nameFilter = domainFilter; };
```

### Which resolver, where

| Where the reference sits                         | Use                                                                                                                                            | Why                                                                                                                                                                         |
| ------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| a config body (option value, `config = …`)       | `config.lib.neg.path` / `readFile` / `files.<…>`                                                                                               | `config` is already the module's own argument                                                                                                                               |
| a top-level `let` of a module                    | `let r = neg.rooted repoRoot; in r.path "files/x"`                                                                                             | `config.lib.neg.*` there is an **infinite recursion**: module arguments are forced while the module is being collected (`hosts/trantor/services/telegram-units.nix` hit it) |
| an overlay file (`overlays/<domain>.nix`)        | `paths.path "files/…"` — `overlays/default.nix` hands `paths` to every overlay; a package it calls gets it injected by `neg.functions.callPkg` | no `config` at all; the resolver is built once in `overlays/default.nix` (`neg.rooted ../.`) and handed to every overlay through `importOvP`                                |
| a package referring to a recipe in another flake | `callPkg (inputs.<repo> + "/<name>/package.nix") { }`                                                                                          | the recipes moved out of this tree; a call site names the input, never a relative path                                                                                      |

`config.lib.neg.files` is the whole `files/` directory as one attribute set (built lazily,
`extensions = "any"`, so keys drop their extension and colliding names keep the full one), for
references whose target is data rather than a path string.

From the shell, `paths` (a `~/.local/bin` tool, wrapped as `just paths`) answers the same questions:
`paths keys files --any` prints what to write for `files/…` (the keys tool defaults to `.nix`, and
`files/` is data), `paths keys modules --any` does the same for the module tree,
`paths refs systemd-user` shows every reference to a name, `paths find wl-monitor` picks a file with
fzf and lists who uses it, and
`paths resolve ../../../lib/x.nix --from hosts/trantor/services/y.nix` resolves a relative reference
(and warns when it leaves the repo).

The rule is enforced: the `paths` gate (`tooling/checks/devchecks/`, run by `just lint`) fails on
**any** `../` in `modules/`, `hosts/` and `overlays/` — the three trees are at zero. A line that
truly must go up carries `# allow-relative: <reason>` on itself or the line before it; a file whose
`../` all belong to something embedded (a build script walking the unpacked source tree) carries
`# allow-relative-file: <reason>` and is listed by the guard, so the exemption stays visible.
