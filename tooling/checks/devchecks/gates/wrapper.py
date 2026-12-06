"""Guard: the `nix` shim survives a read-only `$HOME`.

`modules/user/nix-maid/cli/local-bin/bin/nix` is the `~/.local/bin` wrapper that
keeps `nix …` usable inside a DSH workspace-write sandbox, where `$HOME` is
read-only while the workspace and `/tmp` stay writable. The contract pinned
here:

  * a writable default cache root is left alone (pure passthrough);
  * an unusable default cache root moves XDG_CACHE_HOME to the scratch root;
  * an unusable scratch root leaves the environment alone and says so;
  * the real binary always receives the arguments unchanged;
  * a missing real binary exits 127 instead of silently doing nothing.

Hermetic: the "real nix" is a fixture that prints what it received, the cache
roots live in a per-case temporary tree, and nothing touches the store.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from ..repo import Repo

# Default location of the shim, resolved inside whatever checkout the gate
# runs against: a flake check copies the shim into its scratch root and runs
# `devchecks nix-wrapper --root <scratch>`.
DEFAULT_WRAPPER = "modules/user/nix-maid/cli/local-bin/bin/nix"

# What the fixture "real nix" prints: the cache root it was handed and the
# arguments it received.
REAL_NIX = """{interpreter}
printf 'cache=%s\\n' "${{XDG_CACHE_HOME:-}}"
printf 'args=%s\\n' "$*"
"""


def _fail(message: str) -> int:
    print(f"FAIL: {message}", file=sys.stderr)
    return 1


def _shim(
    bash: str,
    wrapper: str,
    real: Path,
    cache: Path,
    scratch: Path | None,
    *args: str,
) -> subprocess.CompletedProcess[str]:
    """Run the wrapper the way the shell does: cache and scratch in the env."""
    env = os.environ.copy()
    env["XDG_CACHE_HOME"] = str(cache)
    env["NIX_SANDBOX_REAL"] = str(real)
    if scratch is None:
        env.pop("NIX_SANDBOX_CACHE", None)
    else:
        env["NIX_SANDBOX_CACHE"] = str(scratch)
    return subprocess.run(
        [bash, wrapper, *args],
        capture_output=True,
        text=True,
        check=False,
        env=env,
    )


def _output(stdout: str) -> str:
    """`$(...)` drops the trailing newline; compare the same way."""
    return stdout.rstrip("\n")


def run(repo: Repo, wrapper: str | Path | None = None) -> int:
    path = Path(wrapper) if wrapper else repo.path(DEFAULT_WRAPPER)
    if not path.is_file():
        # The guard has nothing to exercise: report the checkout, not a crash.
        return _fail(f"wrapper not found: {path}")

    bash = shutil.which("bash") or "/bin/bash"
    with tempfile.TemporaryDirectory(prefix="nix-wrapper-gate-") as tmp:
        work = Path(tmp)
        # The fixture needs an absolute shebang: a build sandbox has no
        # /usr/bin/env.
        real = work / "real-nix"
        real.write_text(REAL_NIX.format(interpreter=f"#!{bash}"))
        real.chmod(0o755)

        # 1. Writable default cache: the wrapper must not relocate, and must
        #    forward every argument (including one with a space) verbatim.
        writable = work / "writable"
        (writable / "nix").mkdir(parents=True)
        proc = _shim(
            bash,
            str(path),
            real,
            writable,
            work / "scratch-a",
            "flake",
            "update",
            "a b",
        )
        expected = f"cache={writable}\nargs=flake update a b"
        if _output(proc.stdout) != expected:
            return _fail(
                "writable cache was not passed through:"
                f" {_output(proc.stdout)}"
            )

        # 2. Unusable default cache (a regular file where the fetcher-locks
        #    dir would go, so no permission dance is needed): XDG_CACHE_HOME
        #    moves to the scratch root, arguments still unchanged.
        blocked = work / "blocked"
        blocked.mkdir()
        (blocked / "nix").write_text("")
        scratch_b = work / "scratch-b"
        proc = _shim(
            bash, str(path), real, blocked, scratch_b, "flake", "update"
        )
        expected = f"cache={scratch_b}\nargs=flake update"
        if _output(proc.stdout) != expected:
            return _fail(
                f"read-only cache was not relocated: {_output(proc.stdout)}"
            )

        # 3. Unusable scratch root too (regular file again): the wrapper must
        #    warn and pass the original environment through, not invent a
        #    cache. The warning is checked on stderr alone, and the added
        #    arguments on stdout alone; two runs, as before.
        scratch_c = work / "scratch-c"
        scratch_c.write_text("")
        warned = _shim(
            bash,
            str(path),
            real,
            blocked,
            scratch_c,
            "eval",
            "--raw",
            "--expr",
            "1",
        )
        warning = "read-only and no usable scratch cache"
        if warning not in warned.stderr:
            return _fail(
                "missing warning for an unusable scratch root:"
                f" {_output(warned.stderr)}"
            )
        proc = _shim(
            bash,
            str(path),
            real,
            blocked,
            scratch_c,
            "eval",
            "--raw",
            "--expr",
            "1",
        )
        expected = f"cache={blocked}\nargs=eval --raw --expr 1"
        if _output(proc.stdout) != expected:
            return _fail(
                "environment was mutated without a scratch root:"
                f" {_output(proc.stdout)}"
            )

        # 4. A missing real binary is a hard failure with a shell-standard 127.
        proc = _shim(
            bash, str(path), work / "absent", writable, None, "--version"
        )
        if proc.returncode != 127:
            return _fail(
                f"missing real binary exited {proc.returncode}, expected 127"
            )

    print("check: nix wrapper OK (4 cases)")
    return 0
