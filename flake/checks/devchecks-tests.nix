{
  pkgs,
  mkScriptCheck,
  ...
}:
# The pytest suite behind `tooling/checks/devchecks/` — the gate implementations
# themselves. Each test builds a throwaway checkout under $TMPDIR and asserts
# the diagnostic a gate prints for a known-bad tree, so a gate that silently
# stops catching its violation fails here instead of in a commit.
#
# `-p no:cacheprovider` and PYTHONDONTWRITEBYTECODE keep pytest from writing
# into the read-only store copy of `tooling/checks`.
mkScriptCheck "devchecks-tests"
  [
    pkgs.python3
    pkgs.python3Packages.pytest
    pkgs.git
    # The syntax gate's parsers, in the same shape the lint devshell has them:
    # a test whose tool is absent skips itself with a reason, and a check that
    # skips half its cases proves nothing.
    pkgs.luajit
    pkgs.nodejs
    pkgs.jq
    pkgs.oils-for-unix
  ]
  ''
    cd ${../../tooling/checks}
    PYTHONDONTWRITEBYTECODE=1 python3 -m pytest tests -q -p no:cacheprovider
  ''
