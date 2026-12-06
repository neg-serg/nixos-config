"""`paths`: no `../..` chains, no absolute `/home/<user>`, both reported."""

from __future__ import annotations

from devchecks.gates import paths

CLEAN = "{ }\n"
CHAIN = "{ a = ../../files/x.nix; }\n"
HOME = '{\n  home = "/home/alice/doc";\n}\n'


def _skeleton(tree) -> None:
    """One .nix file per scanned tree so both rules find their directories."""
    tree.write("modules/base.nix", CLEAN)
    tree.write("hosts/base.nix", CLEAN)
    tree.write("overlays/base.nix", CLEAN)
    tree.write("lib/base.nix", CLEAN)


def test_clean_tree_passes(tree, capsys):
    _skeleton(tree)

    assert paths.run(tree.repo) == 0
    captured = capsys.readouterr()
    assert captured.err == ""
    assert (
        "Checking for repo-root references written as ../.. chains..."
        in captured.out
    )
    assert (
        "OK: no repo-root references as ../.. chains (3 files scanned)"
        in captured.out
    )
    assert "Absolute home path guard: OK" in captured.out


def test_comment_text_is_stripped(tree, capsys):
    _skeleton(tree)
    tree.write(
        "modules/base.nix", "# see ../../docs/x.nix\n{ a = 1; } # ../../y\n"
    )

    assert paths.run(tree.repo) == 0
    assert "Absolute home path guard: OK" in capsys.readouterr().out


def test_relative_chain_fails(tree, capsys):
    _skeleton(tree)
    tree.write("modules/base.nix", "{ a = 1; }\n{ a = ../../files/x.nix; }\n")

    assert paths.run(tree.repo) == 1
    captured = capsys.readouterr()
    assert "FAIL: 3 files scanned, repo-root references found:" in captured.err
    assert "modules/base.nix:2: { a = ../../files/x.nix; }" in captured.err
    assert (
        "Use config.lib.neg.path/readFile/files in a config body,"
        in captured.err
    )
    # Rule 2 still ran and passed: one rule's failure does not hide the other.
    assert "Absolute home path guard: OK" in captured.out


def test_relative_marker_on_the_line_passes(tree, capsys):
    _skeleton(tree)
    tree.write(
        "modules/base.nix",
        "{ a = ../../files/x.nix; } # allow-relative: embedded build\n",
    )

    assert paths.run(tree.repo) == 0
    assert "Absolute home path guard: OK" in capsys.readouterr().out


def test_relative_marker_on_the_line_before_passes(tree, capsys):
    _skeleton(tree)
    tree.write(
        "modules/base.nix",
        "# allow-relative: embedded build\n{ a = ../../files/x.nix; }\n",
    )

    assert paths.run(tree.repo) == 0
    assert "Absolute home path guard: OK" in capsys.readouterr().out


def test_relative_marker_does_not_leak_across_files(tree, capsys):
    _skeleton(tree)
    tree.write(
        "modules/base.nix", "{ a = 1; } # allow-relative: not for hosts\n"
    )
    tree.write("hosts/base.nix", CHAIN)

    assert paths.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "hosts/base.nix:1: { a = ../../files/x.nix; }" in err
    assert "modules/base.nix:" not in err


def test_whole_file_opt_out_is_listed(tree, capsys):
    _skeleton(tree)
    tree.write(
        "modules/embed.nix",
        "# allow-relative-file: embedded build script\n{ a = ../../../up.nix; }\n",
    )

    assert paths.run(tree.repo) == 0
    captured = capsys.readouterr()
    assert captured.err == ""
    assert "  exempt (allow-relative-file): modules/embed.nix" in captured.out
    # The exempt file stays in the scanned count the shell printed.
    assert "(4 files scanned)" in captured.out


def test_missing_directory_fails(tree, capsys):
    tree.write("modules/base.nix", CLEAN)
    tree.write("hosts/base.nix", CLEAN)
    tree.write("lib/base.nix", CLEAN)

    assert paths.run(tree.repo) == 1
    captured = capsys.readouterr()
    assert (
        f"missing required directory: {tree.repo.root / 'overlays'}"
        in captured.err
    )
    assert "Checking for repo-root references" not in captured.out
    # Rule 2 still runs after rule 1 bailed out.
    assert "Absolute home path guard: OK" in captured.out


def test_missing_lib_dir_fails_the_home_rule(tree, capsys):
    # An incomplete checkout keeps failing rule 2, as it did under pipefail.
    tree.write("modules/base.nix", CLEAN)
    tree.write("hosts/base.nix", CLEAN)
    tree.write("overlays/base.nix", CLEAN)

    assert paths.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "Absolute home path guard: FAILED" in err
    assert "modules/base.nix:" not in err


def test_absolute_home_fails(tree, capsys):
    _skeleton(tree)
    tree.write("modules/base.nix", HOME)

    assert paths.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "modules/base.nix:" in err
    assert '2:  home = "/home/alice/doc";' in err
    assert (
        "Absolute home path guard: FAILED"
        " (use config.lib.neg.homeDir or pass homeDir)" in err
    )


def test_absolute_home_in_lib_is_scanned(tree, capsys):
    _skeleton(tree)
    tree.write("lib/base.nix", HOME)

    assert paths.run(tree.repo) == 1
    assert "lib/base.nix:" in capsys.readouterr().err


def test_home_marker_on_the_line_passes(tree, capsys):
    _skeleton(tree)
    tree.write(
        "modules/base.nix",
        '{ home = "/home/alice/doc"; } # allow-absolute-home: fixtures\n',
    )

    assert paths.run(tree.repo) == 0
    assert "Absolute home path guard: OK" in capsys.readouterr().out


def test_home_marker_on_the_line_before_passes(tree, capsys):
    _skeleton(tree)
    tree.write(
        "modules/base.nix",
        "# allow-absolute-home: fixtures\n" '{ home = "/home/alice/doc"; }\n',
    )

    assert paths.run(tree.repo) == 0
    assert "Absolute home path guard: OK" in capsys.readouterr().out


def test_home_marker_two_lines_above_passes(tree, capsys):
    _skeleton(tree)
    tree.write(
        "modules/base.nix",
        "# allow-absolute-home: fixtures\n"
        "# the helper takes homeDir as an argument\n"
        '{ home = "/home/alice/doc"; }\n',
    )

    assert paths.run(tree.repo) == 0
    assert "Absolute home path guard: OK" in capsys.readouterr().out


def test_home_marker_three_lines_above_does_not_help(tree, capsys):
    _skeleton(tree)
    tree.write(
        "modules/base.nix",
        "# allow-absolute-home: fixtures\n"
        "# a marker this far up is not looked at\n"
        "# so the path below is a violation\n"
        '{ home = "/home/alice/doc"; }\n',
    )

    assert paths.run(tree.repo) == 1
    assert '4:{ home = "/home/alice/doc"; }' in capsys.readouterr().err


def test_home_comment_text_is_stripped(tree, capsys):
    _skeleton(tree)
    tree.write(
        "modules/base.nix",
        "# /home/alice/doc in a comment\n{ a = 1; } # /home/alice/doc\n",
    )

    assert paths.run(tree.repo) == 0
    assert "Absolute home path guard: OK" in capsys.readouterr().out


def test_home_path_inside_a_token_is_ignored(tree, capsys):
    _skeleton(tree)
    tree.write("modules/base.nix", '{ a = "srv/home/alice/doc"; }\n')

    assert paths.run(tree.repo) == 0
    assert "Absolute home path guard: OK" in capsys.readouterr().out


def test_both_rules_are_reported_in_one_run(tree, capsys):
    _skeleton(tree)
    tree.write("modules/chain.nix", CHAIN)
    tree.write("modules/home.nix", HOME)

    assert paths.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "modules/chain.nix:1: { a = ../../files/x.nix; }" in err
    assert "modules/home.nix:" in err
    assert '2:  home = "/home/alice/doc";' in err
    assert "Absolute home path guard: FAILED" in err
