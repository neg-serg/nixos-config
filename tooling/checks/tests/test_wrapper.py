"""`nix-wrapper`: the shim relocates only an unusable cache and always execs."""

from __future__ import annotations

from devchecks.gates.wrapper import run

# A fixture wrapper that satisfies the pinned contract: the gate under test is
# the Python port, so the shim lives here instead of being read from the real
# checkout.
WRAPPER = """\
#!/usr/bin/env bash
set -uo pipefail

real="${NIX_SANDBOX_REAL:-/run/current-system/sw/bin/nix}"
if [ ! -x "$real" ]; then
  printf 'nix: %s is not executable\\n' "$real" >&2
  exit 127
fi

cache="${XDG_CACHE_HOME:-$HOME/.cache}"
probe="$cache/nix/.wrapper-probe.$$"
if ! { mkdir -p "$cache/nix" && : > "$probe"; } 2> /dev/null; then
  scratch="${NIX_SANDBOX_CACHE:-${TMPDIR:-/tmp}/nix-cache-$(id -u)}"
  if mkdir -p "$scratch/nix" 2> /dev/null && [ -O "$scratch" ]; then
    export XDG_CACHE_HOME="$scratch"
  else
    printf 'nix: %s is read-only and no usable scratch cache\\n' \\
      "$cache" >&2
  fi
else
  rm -f "$probe" 2> /dev/null
fi

exec "$real" "$@"
"""


def _write(tree, body: str = WRAPPER) -> str:
    path = tree.write("nix-shim", body)
    path.chmod(0o755)
    return str(path)


def test_contract_passes(tree, capsys):
    wrapper = _write(tree)

    assert run(tree.repo, wrapper) == 0
    assert "check: nix wrapper OK (4 cases)" in capsys.readouterr().out


def test_writable_cache_must_not_be_relocated(tree, capsys):
    # Always relocates, even when the default cache is perfectly writable.
    wrapper = _write(
        tree,
        "#!/usr/bin/env bash\n"
        'real="${NIX_SANDBOX_REAL:?}"\n'
        '[ -x "$real" ] || exit 127\n'
        'export XDG_CACHE_HOME="${NIX_SANDBOX_CACHE}"\n'
        'exec "$real" "$@"\n',
    )

    assert run(tree.repo, wrapper) == 1
    assert "writable cache was not passed through" in (capsys.readouterr().err)


def test_read_only_cache_must_be_relocated(tree, capsys):
    # Pure passthrough: no relocation, so the blocked cache leaks through.
    wrapper = _write(
        tree,
        "#!/usr/bin/env bash\n"
        'real="${NIX_SANDBOX_REAL:?}"\n'
        '[ -x "$real" ] || exit 127\n'
        'exec "$real" "$@"\n',
    )

    assert run(tree.repo, wrapper) == 1
    assert "read-only cache was not relocated" in capsys.readouterr().err


def test_unusable_scratch_must_warn(tree, capsys):
    # Relocates when it can, but says nothing when the scratch root is unusable.
    silent = WRAPPER.replace(
        "    printf 'nix: %s is read-only and no usable scratch cache\\n'"
        ' \\\n      "$cache" >&2',
        "    :",
    )
    assert silent != WRAPPER
    wrapper = _write(tree, silent)

    assert run(tree.repo, wrapper) == 1
    assert "missing warning for an unusable scratch root" in (
        capsys.readouterr().err
    )


def test_missing_real_binary_must_exit_127(tree, capsys):
    wrapper = _write(tree, WRAPPER.replace("  exit 127", "  exit 0"))

    assert run(tree.repo, wrapper) == 1
    assert "missing real binary exited 0, expected 127" in (
        capsys.readouterr().err
    )


def test_default_wrapper_path_is_used(tree, capsys):
    path = tree.write("modules/user/nix-maid/cli/local-bin/bin/nix", WRAPPER)
    path.chmod(0o755)

    assert run(tree.repo) == 0
    assert "check: nix wrapper OK (4 cases)" in capsys.readouterr().out


def test_missing_wrapper_fails(tree, capsys):
    assert run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "FAIL: wrapper not found:" in err
    assert "modules/user/nix-maid/cli/local-bin/bin/nix" in err
