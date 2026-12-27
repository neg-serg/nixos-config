{
  config,
  pkgs,
  ...
}:
let
  onDemand = config.lib.neg.onDemand pkgs;
in
{
  environment.systemPackages = [
    pkgs.git-absorb # auto-squash fixup commits into their target
    pkgs.git-crypt # git-based encryption
    pkgs.git-extras # git extra commands
    pkgs.git-filter-repo # quickly rewrite git history
    pkgs.git-lfs # git extension for large files
    pkgs.git-revise # edit/reword/split commits in place
    pkgs.git # my favorite DVCS
    # GitHub CLI and its Actions TUI: needed for the occasional PR/issue
    # lookup, so both are launchers that build on first call.
    (onDemand {
      name = "gh";
      attr = "gh";
    })
    (onDemand {
      name = "gh-enhance";
      attr = "gh-enhance";
    })
    pkgs.gist # manage GitHub gists
  ];
}
