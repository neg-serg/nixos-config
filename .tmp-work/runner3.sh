#!/usr/bin/env bash
# Third repository-scoped runner for neg-serg/aurora, same labels as the first two.
set -euo pipefail

n=3
root="$HOME/.github-runner-$n"
dist="$HOME/.local/share/aurora-ci-runner-$n"
unitdir="$HOME/.local/share/systemd/user"
unit="$unitdir/aurora-ci-runner-$n.service"

mkdir -p "$root" "$dist" "$unitdir/default.target.wants"

if [ ! -e "$dist/.nix-runner" ]; then
  nix build nixpkgs#github-runner --out-link "$dist/.nix-runner"
fi

if [ ! -f "$root/.runner" ]; then
  token=$(gh api -X POST repos/neg-serg/aurora/actions/runners/registration-token --jq .token)
  RUNNER_ROOT="$root" "$dist/.nix-runner/bin/config.sh" \
    --url https://github.com/neg-serg/aurora \
    --token "$token" \
    --name "trantor-aurora-$n" \
    --labels self-hosted,Linux,X64,trantor \
    --unattended \
    --replace > /dev/null
  unset token
fi

cat > "$unit" << UNIT
[Unit]
Description=GitHub Actions runner $n for neg-serg/aurora
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$root
ExecStart=$dist/.nix-runner/bin/run.sh
Environment=RUNNER_ROOT=$root
Restart=always
RestartSec=10
KillMode=process
Environment=HOME=$HOME
Environment=PATH=/run/current-system/sw/bin:$HOME/.nix-profile/bin:/usr/bin:/bin

[Install]
WantedBy=default.target
UNIT

ln -sfn "../aurora-ci-runner-$n.service" "$unitdir/default.target.wants/aurora-ci-runner-$n.service"
systemctl --user daemon-reload
systemctl --user start "aurora-ci-runner-$n.service"
sleep 6
systemctl --user is-active "aurora-ci-runner-$n.service"
gh api repos/neg-serg/aurora/actions/runners --jq '.runners[] | {name,status}'
