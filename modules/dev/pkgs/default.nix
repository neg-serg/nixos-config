{
  lib,
  pkgs,
  config,
  ...
}:
let
  onDemand = config.lib.neg.onDemand pkgs;
in
{
  environment.systemPackages = lib.unique ([
    pkgs.hyperfine # benchmarking tool
    pkgs.just # command runner for project tasks
    pkgs.tack # pin manager: `just update`, `just bump-own`, `tack look`
    pkgs.pahole # inspect/decode DWARF and BTF type info (dwarves suite)
    pkgs.pkgconf # pkg-config wrapper
    pkgs.neg.ftlc # C23/C++23 compiler with its own runtime and standard library
    (onDemand {
      name = "scc";
      attr = "scc";
    }) # parallel code counter, built on first use
    pkgs.shfmt # shell formatter
    pkgs.strace # trace syscalls
    (onDemand {
      name = "strace-tui";
      attr = "strace-tui";
    }) # syscall-trace explorer for strace output, built on first run
    pkgs.uv # Python package manager (uvx for MCP servers like qdrant, blender, wireshark, arxiv, serena)
  ]);

  # oh-my-openagent MCP plugin hardcodes /usr/bin/uvx for Python-based MCP servers
  # (qdrant, blender, wireshark, arxiv, serena). NixOS installs uvx under
  # /run/current-system/sw/bin, so we bridge the gap with a symlink.
  system.activationScripts.uvxCompatSymlink = ''
    mkdir -p /usr/bin
    ln -sfn ${lib.getExe' pkgs.uv "uvx"} /usr/bin/uvx
  '';
}
