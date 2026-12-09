{ pkgs, ... }: {
  packages = [
    pkgs.deadnix # unused code detector
    pkgs.hyperfine # command-line benchmarking tool
    pkgs.jq # json processor
    pkgs.just # command runner
    pkgs.nil # nix language server
    pkgs.nixfmt # nix formatter
    pkgs.perf # Linux profiling with perf_events (top-level alias; tracks kernel version)
    pkgs.statix # nix antipattern linter
    pkgs.tack # pin manager behind `just update` and `just bump-own`
    pkgs.valgrind # Tool for debugging and profiling
    # Linters/Formatters required by 'just lint' (moved from system pkgs)
    pkgs.black # Python code formatter
    pkgs.luajit # Lua syntax checker
    pkgs.mypy # Optional static typing for Python
    pkgs.ruff # Extremely fast Python linter and code formatter
    pkgs.stylua # Opinionated Lua code formatter
    # Language servers for the default shell: Markdown and XML are edited here
    # often enough to keep them one `nix develop` away, not in system-path.
    pkgs.lemminx # XML LSP
    pkgs.marksman # Markdown LSP
  ];
}
