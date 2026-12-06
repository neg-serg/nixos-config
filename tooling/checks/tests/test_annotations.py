"""`annotations`: package lists carry a comment; constructors are exempt."""

from __future__ import annotations

import pytest

# The module is `annotated`, not `annotations`: the package binds that name to
# the `__future__` feature. See the gate's docstring.
from devchecks.gates.annotated import run

PACKAGE = (
    "{ pkgs }:\n{\n  environment.systemPackages = [\n    pkgs.hello\n  ];\n}\n"
)


def test_annotated_package_passes(tree, capsys):
    tree.write(
        "modules/cli/default.nix",
        "{ pkgs }:\n"
        "{\n"
        "  environment.systemPackages = [\n"
        "    pkgs.hello # a friendly greeting tool\n"
        "  ];\n"
        "}\n",
    )

    assert run(tree.repo) == 0
    out = capsys.readouterr().out
    assert "Checking for unannotated package references in modules/..." in out
    assert (
        "All package references appear to have annotations. Good job!" in out
    )


def test_unannotated_package_fails(tree, capsys):
    tree.write("modules/cli/default.nix", PACKAGE)

    assert run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "Error: Found unannotated package references:" in out
    assert "modules/cli/default.nix:4:    pkgs.hello" in out
    assert "Please add a short inline comment to each package, e.g.:" in out
    assert "  pkgs.hello # a friendly greeting tool" in out


def test_comment_anywhere_exempts_the_line(tree, capsys):
    tree.write(
        "modules/cli/default.nix",
        "{ pkgs }:\n"
        "{\n"
        "  environment.systemPackages = [\n"
        "    pkgs.hello # still annotated\n"
        "    pkgs.hello #\n"
        "  ];\n"
        "}\n",
    )

    assert run(tree.repo) == 0
    assert "All package references appear" in capsys.readouterr().out


def test_mid_line_reference_is_not_scanned(tree, capsys):
    tree.write(
        "modules/cli/default.nix",
        "{ pkgs }:\n" "{ greeting = pkgs.hello; }\n",
    )

    assert run(tree.repo) == 0
    assert "All package references appear" in capsys.readouterr().out


@pytest.mark.parametrize(
    "line",
    [
        "pkgs.lib.mkForce true",
        "pkgs.stdenv.mkDerivation { }",
        "pkgs.system",
        "pkgs.config.allowUnfree",
        "pkgs.callPackage ./x.nix { }",
        'pkgs.writeText "x" "y"',
        "pkgs.fetchurl { }",
        "pkgs.python3Packages.requests",
        "pkgs.buildEnv { }",
        'pkgs.runCommand "x" { } ""',
        "pkgs.symlinkJoin { }",
        "pkgs.replaceVars ./x.nix { }",
        "pkgs.override { }",
        "pkgs.neg = { };",
        "pkgs.recurseIntoAttrs { }",
        "pkgs.linuxPackages.foo",
        "inherit (pkgs) hello;",
        "with pkgs;",
    ],
)
def test_excluded_constructors_pass(tree, capsys, line):
    tree.write(
        "modules/cli/default.nix",
        "{ pkgs }:\n"
        "{\n"
        "  environment.systemPackages = [\n"
        f"    {line}\n"
        "  ];\n"
        "}\n",
    )

    assert run(tree.repo) == 0
    assert "All package references appear" in capsys.readouterr().out


def test_inputs_are_scanned_too(tree, capsys):
    tree.write(
        "modules/cli/default.nix",
        "{ inputs }:\n" "{ x = [\n" "    inputs.nixpkgs\n" "  ]; }\n",
    )

    assert run(tree.repo) == 1
    assert "modules/cli/default.nix:3:    inputs.nixpkgs" in (
        capsys.readouterr().out
    )


def test_files_outside_modules_are_ignored(tree, capsys):
    tree.write(
        "hosts/trantor/default.nix", "{ pkgs }:\n{ hello = pkgs.hello; }\n"
    )
    tree.write("modules/cli/default.nix", PACKAGE)
    tree.write("hosts/edge/default.nix", "pkgs.hello\n")

    assert run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "modules/cli/default.nix:4" in out
    assert "hosts/edge" not in out


def test_missing_modules_directory_passes(tree, capsys):
    tree.write("README.md", "nothing to scan\n")

    assert run(tree.repo) == 0
    assert "All package references appear" in capsys.readouterr().out
