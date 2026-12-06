{ pkgs, ... }:
# Lightweight devshell for 'just lint' / .githooks/pre-commit.
# No preCommit shellHook here (unlike base.nix) so running the lint suite
# never touches .git/hooks. Keep the tool list in sync with base.nix.
{
  packages = [
    pkgs.just # command runner
    pkgs.jq # json processor
    # Nix linters/formatters
    pkgs.nixfmt # nix formatter
    pkgs.deadnix # unused code detector
    pkgs.statix # nix antipattern linter
    # Python
    pkgs.black # Python code formatter
    pkgs.ruff # Python linter
    pkgs.python3 # for YAML/TOML syntax checks and the devchecks gates
    pkgs.python3Packages.pytest # test suite behind tooling/checks/devchecks
    pkgs.python3Packages.pyyaml # YAML syntax check
    # Lua
    pkgs.stylua # Lua formatter
    # QML
    pkgs.selene # Lua linter
    # Shell
    pkgs.oils-for-unix # osh/ysh: bash-compatible shell for the osh -n syntax guard
    # TOML
    pkgs.taplo # TOML formatter/linter
  ];
}
