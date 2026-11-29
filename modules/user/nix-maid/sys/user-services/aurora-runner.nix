{
  pkgs,
  config,
  ...
}:
let
  systemdUser = config.lib.neg.systemdUser;
  home = config.lib.neg.homeDir;

  # The three repository-scoped runners for neg-serg/aurora (docs in the aurora repo,
  # `docs/ci.md`): two jobs run at once, and the labels are what GitHub matches.
  #
  # Registration is stateful and stays a one-off — `config.sh --url … --token … --name … --labels
  # self-hosted,Linux,X64,trantor --unattended` writes `.runner` and `.credentials` under the
  # runner root. These units only start what is already registered, so a missing root fails with
  # the runner's own message instead of a password prompt in an activation script. The package is
  # the host's (`pkgs.github-runner`), not a user-built out-link, so a nixpkgs bump moves all
  # three together.
  runners = {
    aurora-ci-runner = "${home}/.github-runner";
    aurora-ci-runner-2 = "${home}/.github-runner-2";
    aurora-ci-runner-3 = "${home}/.github-runner-3";
  };

  mkRunner =
    name: root:
    systemdUser.mkUserService {
      presets = [
        "defaultWanted"
        "restartAlways"
      ];
      description = "GitHub Actions runner for neg-serg/aurora (${name})";
      serviceConfig = {
        WorkingDirectory = root;
        ExecStart = "${pkgs.github-runner}/bin/run.sh";
        # The listener forks workers; killing only the main process lets a job finish rather than
        # orphaning it when systemd restarts the unit.
        KillMode = "process";
        RestartSec = 10;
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
