{
  config,
  ...
}:
let
  systemdUser = config.lib.neg.systemdUser;
  home = config.lib.neg.homeDir;

  # The repository-scoped runners for neg-serg/aurora (the aurora repo documents them in
  # `docs/ci.md`): two jobs run at once, and the labels are what GitHub matches. A third listener
  # was measured and removed: with three jobs compiling at the same time the gate's own steps went
  # from 22 s to 92 s and the run from 2m46s to 3m37s — two Rust builds already fill the machine.
  #
  # Registration is stateful and stays a one-off — `config.sh --url … --token … --name … --labels
  # self-hosted,Linux,X64,trantor --unattended` writes `.runner` and `.credentials` under the
  # runner root. These units only start what is already registered, so a missing root fails with
  # the runner's own message instead of a password prompt in an activation script.
  #
  # The binaries come from each runner's own out-link
  # (`nix build nixpkgs#github-runner --out-link ~/.local/share/aurora-ci-runner/.nix-runner`), not
  # from `pkgs.github-runner`: that package is a .NET application whose closure carries the SDK —
  # LLVM and .NET built from source here — and a CI unit has no business adding that to the system
  # profile. The out-link is the same one the aurora docs' update procedure writes.
  runners = {
    aurora-ci-runner = {
      root = "${home}/.github-runner";
      dist = "${home}/.local/share/aurora-ci-runner";
    };
    aurora-ci-runner-2 = {
      root = "${home}/.github-runner-2";
      dist = "${home}/.local/share/aurora-ci-runner-2";
    };
  };

  mkRunner =
    name:
    { root, dist }:
    systemdUser.mkUserService {
      presets = [
        "defaultWanted"
        "restartAlways"
      ];
      description = "GitHub Actions runner for neg-serg/aurora (${name})";
      serviceConfig = {
        WorkingDirectory = root;
        ExecStart = "${dist}/.nix-runner/bin/run.sh";
        # The default KillMode (control-group) is deliberate: `process` kills only `run.sh`, and the
        # listener is its child, so a `systemctl restart` left the old listener running and the
        # next one competing with it for the same registration (observed). An explicit stop cancels
        # the job, which is what a stop means.
        RestartSec = 10;
        # A stop is not free: on SIGTERM the listener deletes its broker session
        # (`DELETE /session`). During a shutdown the network stack is already going
        # away, so the request hangs for its 10 s timeout and the runner backs off
        # ~11 s before the next attempt; the stop ends at exactly 30.0 s, which is
        # the runner/worker deadline it logs at start. That wait was the whole
        # shutdown delay on two reboots, with both listeners in parallel. A skipped
        # session delete is harmless: the next start logs `Conflict. Retrying until
        # reconnected` once and recovers by itself. Cap the wait; don't stall every
        # reboot.
        TimeoutStopSec = "10s";
        Environment = [
          "RUNNER_ROOT=${root}"
          "HOME=${home}"
          # The runner's own PATH, not the session's: the jobs get a shell whose `nix` is the
          # system wrapper, and the sccache daemon they talk to is a separate service.
          "PATH=/run/current-system/sw/bin:${home}/.nix-profile/bin:/usr/bin:/bin"
        ];
      };
    };
in
{
  systemd.user.services = builtins.mapAttrs mkRunner runners;
}
