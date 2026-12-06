# `nix-apps` — list/status/update/clean for the on-demand GC roots. A root under
# ~/.local/state/nix-apps/<name> (or /var/lib/nix-apps/<name> for system
# services) is a pin, not a cache: it keeps that exact store path alive until
# `nix-apps update` re-points it or `nix-apps clean` drops it.
{
  pkgs,
  lib,
  config,
  ...
}:
{
  # External roots (vivaldi, telegram-desktop, xray) have no flake attr and come
  # from their own ensure scripts; `status` lists them, `update` skips them.
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "nix-apps";
      # A launcher only builds when its root is missing, so after `just update` a
      # root still points at the old revision; `status` is the drift check. After
      # a switch, `seed` pins every launcher on PATH; `update [name]` re-points
      # roots, `clean <name>` drops one pin and the path survives until GC.
      runtimeInputs = [
        config.nix.package # flake evaluation and nix-store --add-root
        pkgs.coreutils # readlink, rm, head
        pkgs.jq # parse the batched attrNames and dry-run JSON in status
      ];
      # Adding an app: expose a flake attr in flake/packages.nix and wrap it
      # through lib/on-demand-app.nix; a differing attr name needs a pair in
      # map_attr() of nix-apps.sh (docling -> docling-env, searx -> searxng).
      # The file keeps its own shebang so shellcheck can lint it standalone;
      # writeShellApplication adds one, so drop the duplicate here.
      text = lib.removePrefix "#!/usr/bin/env bash\n" (builtins.readFile ./nix-apps.sh);
    })
  ];

  # Shared base for system-service roots (ollama, searx): the ensure oneshots
  # run as the main user and must be able to add roots there.
  systemd.tmpfiles.rules = [
    "d /var/lib/nix-apps 0755 ${config.lib.neg.mainUser} ${config.lib.neg.mainUser} -"
    # Root-owned side of the same mechanism (lib/nix-app-pin.nix): the ensure
    # oneshot stages the build as the main user under /var/lib/nix-apps, then a
    # root oneshot re-pins the resolved store path here. Unit ExecStart names
    # this root, so no process under the main user controls what a system
    # service execs; systemd-tmpfiles recreates it root-owned on every boot.
    "d /var/lib/nix-apps-system 0755 root root -"
  ];
}
