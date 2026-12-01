# Root-side pin for an on-demand app that a *system* service executes.
#
# The ensure scripts (modules/servers/searx, modules/llm) run as the main user
# and materialise the build under /var/lib/nix-apps/<name>, because only that
# user can evaluate the flake (root cannot fetch the private inputs). A system
# service must not execute from a path that user can rewrite, so a root oneshot
# runs this script: it resolves the staging link once and re-pins the target
# under /var/lib/nix-apps-system/<name>, which root owns. Unit ExecStart names
# that root, and the root re-pins whenever the service restarts, so
# `nix-apps update <name>` plus a restart still moves the service to the new
# build.
#
# What this does not do: prove where the build came from. The output is still
# chosen by the main user's flake evaluation, which is this repository's
# existing trust boundary (whoever can write /etc/nixos can request a switch).
# What it removes is the standing writability: no process under the main user
# controls the path the service execs between restarts, and the re-pin rejects
# anything that is not a /nix/store/<pattern> output.
{
  pkgs,
  nix ? pkgs.nix,
}:
{
  name,
  pattern,
}:
pkgs.writeShellScriptBin "nix-app-pin-${name}" ''
  set -euo pipefail
  staging="/var/lib/nix-apps/${name}"
  system="/var/lib/nix-apps-system/${name}"

  if [ ! -e "$staging" ]; then
    echo "nix-app-pin: no staging root at $staging; the ensure unit has not run" >&2
    exit 1
  fi

  out=$(readlink -f "$staging")
  case "$out" in
    /nix/store/*-${pattern}-*) ;;
    *)
      echo "nix-app-pin: refusing $out: not a ${pattern} store path" >&2
      exit 1
      ;;
  esac

  if [ -L "$system" ] && [ "$(readlink -f "$system")" = "$out" ]; then
    exit 0
  fi

  mkdir -p "$(dirname "$system")"
  rm -f "$system"
  ${nix}/bin/nix-store --add-root "$system" --indirect --realise "$out" > /dev/null
  echo "nix-app-pin: ${name} -> $out"
''
