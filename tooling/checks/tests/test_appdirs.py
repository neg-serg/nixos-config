"""`nix-maid-app-dirs`: the importDir contract holds and skipped dirs show up."""

from __future__ import annotations

from pathlib import Path

import pytest

from devchecks.gates.appdirs import run

APPS = "modules/user/nix-maid/apps"
HELPERS = "lib/neg-helpers.nix"

DEFAULT_NIX = """\
{ lib, neg, ... }:
{
  imports = [ (neg.importDir { includeDirs = true; }) ];
}
"""

NIX_HELPERS = """\
{ lib, ... }:
let
  isModuleDir = path: builtins.pathExists (path + "/default.nix");
in
{
  inherit isModuleDir;
}
"""


def _contract(
    tree, default_nix: str = DEFAULT_NIX, helpers: str = NIX_HELPERS
):
    tree.write(f"{APPS}/default.nix", default_nix)
    tree.write(HELPERS, helpers)


def test_intact_contract_passes(tree, capsys):
    _contract(tree)
    tree.write(f"{APPS}/one/default.nix", "{ }\n")
    tree.write(f"{APPS}/data/README.md", "not a module\n")

    assert run(tree.repo) == 0
    out = capsys.readouterr().out
    assert "Checking nix-maid app auto-import contract..." in out
    assert (
        "OK: importDir contract intact; 1 directory(ies) imported,"
        " 1 data directory(ies) skipped automatically" in out
    )
    assert "    skipped (no default.nix): data" in out


def test_skipped_directories_are_sorted(tree, capsys):
    _contract(tree)
    tree.write(f"{APPS}/zdata/x", "x\n")
    tree.write(f"{APPS}/adata/y", "y\n")

    assert run(tree.repo) == 0
    out = capsys.readouterr().out
    assert "0 directory(ies) imported, 2 data directory(ies) skipped" in out
    assert "    skipped (no default.nix): adata zdata" in out


def test_no_skipped_line_without_skipped_dirs(tree, capsys):
    _contract(tree)
    tree.write(f"{APPS}/one/default.nix", "{ }\n")

    assert run(tree.repo) == 0
    out = capsys.readouterr().out
    assert "skipped (no default.nix)" not in out


def test_dot_directory_is_listed(tree, capsys):
    _contract(tree)
    tree.write(f"{APPS}/.hidden/asset", "x\n")

    assert run(tree.repo) == 0
    assert "    skipped (no default.nix): .hidden" in capsys.readouterr().out


def test_plain_files_are_not_directories(tree, capsys):
    _contract(tree)
    tree.write(f"{APPS}/notes.txt", "x\n")

    assert run(tree.repo) == 0
    out = capsys.readouterr().out
    assert "0 directory(ies) imported, 0 data directory(ies) skipped" in out


@pytest.mark.parametrize(
    "rel",
    [
        "modules/user/nix-maid/apps",
        "modules/user/nix-maid/apps/default.nix",
        HELPERS,
    ],
)
def test_missing_required_path_fails(tree, capsys, rel):
    # Build a checkout where exactly one required path is absent.
    if rel != APPS:
        tree.write(f"{APPS}/one/default.nix", "{ }\n")
    if rel != APPS and rel != f"{APPS}/default.nix":
        tree.write(f"{APPS}/default.nix", DEFAULT_NIX)
    if rel != HELPERS:
        tree.write(HELPERS, NIX_HELPERS)

    assert run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "missing required path:" in err
    assert Path(rel).name in err


def test_missing_import_dir_call_fails(tree, capsys):
    _contract(tree, default_nix="{ neg, ... }: { imports = [ ]; }\n")
    tree.write(f"{APPS}/one/default.nix", "{ }\n")

    assert run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "does not call neg.importDir." in err
    assert "A hand-rolled builtins.readDir filter imports every entry" in err
    assert "breaks the next system evaluation." in err


def test_include_dirs_not_true_fails(tree, capsys):
    _contract(
        tree,
        default_nix="{ neg, ... }: { imports = [ (neg.importDir { }); ];\n}\n",
    )
    tree.write(f"{APPS}/one/default.nix", "{ }\n")

    assert run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "does not set includeDirs = true" in err
    assert "directories would stop being imported." in err


@pytest.mark.parametrize(
    "helpers",
    [
        # isModuleDir without the default.nix existence check.
        "isModuleDir = path: true;\n",
        # The existence check without the named helper.
        'check = path: builtins.pathExists (path + "/default.nix");\n',
    ],
)
def test_helpers_without_the_guard_fail(tree, capsys, helpers):
    _contract(tree, helpers=helpers)
    tree.write(f"{APPS}/one/default.nix", "{ }\n")

    assert run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "no longer gates directory import on default.nix existence" in err
    assert "expected isModuleDir + builtins.pathExists" in err


def test_overrides_are_honored(tree, capsys):
    tree.write("custom/apps/mine/default.nix", "{ }\n")
    tree.write("custom/helpers.nix", NIX_HELPERS)
    tree.write("custom/apps/default.nix", DEFAULT_NIX)

    assert (
        run(
            tree.repo,
            apps_dir=str(tree.root / "custom/apps"),
            helpers=str(tree.root / "custom/helpers.nix"),
        )
        == 0
    )
    out = capsys.readouterr().out
    assert "1 directory(ies) imported, 0 data directory(ies) skipped" in out


def test_bad_override_fails(tree, capsys):
    tree.write("custom/default.nix", DEFAULT_NIX)
    tree.write("custom/helpers.nix", NIX_HELPERS)

    assert (
        run(
            tree.repo,
            apps_dir=str(tree.root / "custom/nope"),
            helpers=str(tree.root / "custom/helpers.nix"),
        )
        == 1
    )
    assert "missing required path:" in capsys.readouterr().err
