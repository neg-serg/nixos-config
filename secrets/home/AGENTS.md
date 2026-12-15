# AGENTS usage for secrets/home/

Scope

- Applies to user-level secrets in `secrets/home/`.
- Inherits root and `secrets/` AGENTS; this file narrows to nix-maid wiring.

Guidelines

- Declare new secrets in `modules/user/nix-maid/sys/secrets.nix` with the right format/path; gate
  optional secrets with `lib.mkIf (builtins.pathExists ...)` as the existing entries do (vdirsyncer
  is a good example). Keep `owner`/`mode` explicit where the consumer needs them.
- Keep secret files encrypted in place with SOPS (`.sops.yaml`, `.sops`, `.env.sops`); avoid adding
  temporary decrypted copies to git.
- Read decrypted values through `config.sops.secrets.<name>.path` (normally `/run/secrets/<name>`);
  when a runtime copy is required, place it under `$XDG_RUNTIME_DIR` with mode `0600` instead of
  hardcoding another location.
- Note in the relevant module/profile when a new secret becomes required and describe its format
  there (no plaintext template).
