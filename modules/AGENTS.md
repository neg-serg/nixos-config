# AGENTS usage for modules/

Scope

- Applies to the entire `modules/` tree (NixOS modules and nix-maid user config).
- Top-level repo rules from `/etc/nixos/AGENTS.md` still apply.

Guidelines

- Follow the layout in `modules/README.md`: put new modules in the appropriate domain folder — the
  domain's `default.nix` auto-imports sibling `.nix` files and module subdirectories via
  `neg.importDir` (no `modules.nix` registration exists).
- Define new options in `modules/features/<domain>.nix`; update `OPTIONS.md` when a flag's
  composition or behavior changes. `OPTIONS.md` is human-curated — there is no generator.
- Reuse existing helpers (`lib.neg.*`, `mkDefault`/`mkForce` patterns) instead of ad-hoc wiring;
  avoid drive-by refactors.
- Per-user systemd units go through `lib/systemd-user.nix`: use `mkUserService` for module-shaped
  `systemd.user.services.<name>` entries (it emits only the fields you pass and routes scheduling
  through the `presets`/`mkUnitFromPresets` table), and `mkUserOneshot` for the login-oneshot shape.
  Do not hand-roll the attrset — the module shape keeps scheduling in one place. A timer pair goes
  through `mkUserTimer` (user units) or `mkTimer` (system units); the `timer-constructor` rule of
  the `guards` gate rejects a hand-rolled `systemd[.user].timers.<name>` definition.
- Presets carry scheduling (`after`/`wants`/`partOf`/`wantedBy`) *and* service defaults
  (`Restart`/`RestartSec`/`Type`): `defaultWanted`, `restartOnFailure` (`Restart=on-failure`, no
  `RestartSec` — pass your own when the unit had one), `oneshot`, `graphicalSession`,
  `graphicalWanted`, `audioGraph` (client of the running PipeWire graph: after `pipewire` +
  `wireplumber`). Your own `serviceConfig` key wins over the preset, so
  `presets = [ "restartOnFailure" ]; serviceConfig = { RestartSec = 3; }` keeps the shared policy
  and tunes only the delay. A raw `Restart = "on-failure"` inside `systemd.user.services` is
  rejected by the `restart-preset` rule of the `guards` gate (`tooling/checks/devchecks/`;
  system-level `systemd.services` are out of its scope).
- Prefer feature flags for host-specific tweaks; keep secrets out of modules (source from `secrets/`
  imports instead).
