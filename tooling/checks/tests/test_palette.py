"""`shell-palette`: both shell colour files agree, stay on-palette, and parse.

The parser is never the host's `dircolors`: every test points
`DIRCOLORS_PARSERS` at an executable stub, so the rule is exercised without
depending on which coreutils happens to be installed.
"""

from __future__ import annotations

import pytest

from devchecks.gates import palette

THEME = "files/shell/zsh-native-syntax/neg.ini"
DIRCOLORS = "files/shell/dircolors/dircolors"

CLEAN_THEME = "; fixture theme\n[file-extensions]\npng = #005f87\n"
CLEAN_DIRCOLORS = "COLOR all\n.png 00;38;2;0;95;135\n"

# A stand-in for `dircolors`: accepts anything, prints a real LS_COLORS.
STUB = """#!/bin/sh
printf "LS_COLORS='%s';\\nexport LS_COLORS\\n" \\
    "*.tar=01;38;2;116;107;158:*.zip=01;38;2;116;107;158:*.png=00;38;2;0;95;135:*.txt=00;38;2;108;126;150:*.log=01;38;2;54;63;75:*.md=00;38;2;108;126;150"
"""
EMPTY = """#!/bin/sh
printf "LS_COLORS='';\\nexport LS_COLORS\\n"
"""
REJECT = """#!/bin/sh
echo "dircolors: unrecognized keyword: bashrc" >&2
exit 1
"""


def _pair(tree, theme: str = CLEAN_THEME, dircolors: str = CLEAN_DIRCOLORS):
    tree.write(THEME, theme)
    tree.write(DIRCOLORS, dircolors)


def _parser(tree, name: str, body: str) -> str:
    path = tree.write(f".parsers/{name}", body)
    path.chmod(0o755)
    return str(path)


@pytest.fixture
def stub(tree, monkeypatch):
    """`DIRCOLORS_PARSERS` pointing at a parser that accepts the file."""
    path = _parser(tree, "ok", STUB)
    monkeypatch.setenv("DIRCOLORS_PARSERS", path)
    monkeypatch.delenv("DIRCOLORS_PARSERS_REQUIRED", raising=False)
    return path


def test_clean_pair_passes(tree, stub, capsys):
    _pair(tree)

    assert palette.run(tree.repo) == 0
    captured = capsys.readouterr()
    assert captured.out == ""
    assert captured.err == ""


def test_extension_colours_disagree(tree, stub, capsys):
    _pair(
        tree,
        theme="[file-extensions]\ntxt = #005f87\nalz = #005f87\npng = #005f87\n",
        dircolors=(
            "COLOR all\n"
            ".png 00;38;2;108;126;150\n"
            ".alz 00;38;2;116;107;158\n"
            ".txt 00;38;2;108;126;150\n"
        ),
    )

    assert palette.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "  alz                theme #005f87  dircolors #746b9e" in err
    assert "  png                theme #005f87  dircolors #6c7e96" in err
    assert "  txt                theme #005f87  dircolors #6c7e96" in err
    assert (
        f"Shell palette: extension colours disagree between {THEME}"
        f" and {DIRCOLORS}" in err
    )
    # Mismatches are sorted by extension, like the piped `join | sort` was.
    lines = err.splitlines()
    order = [line for line in lines if "theme #005f87" in line]
    assert order[0].startswith("  alz")
    assert order[-1].startswith("  txt")


def test_last_extension_entry_wins(tree, stub, capsys):
    _pair(
        tree,
        theme="[file-extensions]\npng = #005f87\npng = #746b9e\n",
        dircolors="COLOR all\n.png 00;38;2;116;107;158\n",
    )

    assert palette.run(tree.repo) == 0
    assert capsys.readouterr().err == ""


def test_off_palette_colour_fails(tree, stub, capsys):
    _pair(tree, theme="[file-extensions]\ntxt = #abcdef\n")

    assert palette.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "Shell palette: colours outside the palette:" in err
    assert "  #abcdef" in err


def test_comment_colours_are_not_checked(tree, stub, capsys):
    _pair(
        tree,
        theme="; #abcdef in a comment\n[file-extensions]\npng = #005f87\n",
        dircolors="COLOR all\n# #abcdef old comment\n.png 00;38;2;0;95;135\n",
    )

    assert palette.run(tree.repo) == 0
    assert capsys.readouterr().err == ""


def test_256_colour_index_in_dircolors_fails(tree, stub, capsys):
    _pair(
        tree,
        theme="[file-extensions]\n",
        dircolors="COLOR all\n.png 01;38;5;33\n",
    )

    assert palette.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert f"Shell palette: 256-colour indexes left in {DIRCOLORS}:" in err
    assert "  2:.png 01;38;5;33" in err
    assert "  … 1 lines in total" in err


def test_256_colour_report_shows_first_eight_lines(tree, stub, capsys):
    indexes = "".join(
        f".f{number} 01;38;5;{number}\n" for number in range(1, 10)
    )
    _pair(tree, theme="[file-extensions]\n", dircolors=f"COLOR all\n{indexes}")

    assert palette.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "  … 9 lines in total" in err
    assert "  9:.f8 01;38;5;8" in err
    assert ".f9 01;38;5;9" not in err


def test_bare_index_as_theme_colour_fails(tree, stub, capsys):
    _pair(tree, theme="[file-extensions]\nzzz = 33\n")

    assert palette.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "  2: zzz = 33" in err
    assert f"Shell palette: colour indexes left in {THEME}" in err


def test_background_24bit_colour_is_palette_checked(tree, stub, capsys):
    _pair(tree, dircolors="COLOR all\n.png 48;2;1;2;3\n")

    assert palette.run(tree.repo) == 1
    assert "  #010203" in capsys.readouterr().err


def test_malformed_dircolors_line_is_named(tree, monkeypatch, capsys):
    _pair(tree, dircolors=CLEAN_DIRCOLORS + "bashrc 00;38;2;0;95;135\n")
    reject = _parser(tree, "reject", REJECT)
    monkeypatch.setenv("DIRCOLORS_PARSERS", reject)

    assert palette.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert f"Shell palette: {reject} rejects {DIRCOLORS}:" in err
    assert "  dircolors: unrecognized keyword: bashrc" in err
    assert "  3: bashrc 00;38;2;0;95;135" in err
    # The valid first tokens are not named.
    assert "  1:COLOR all" not in err
    assert "  2:.png 00;38;2;0;95;135" not in err


def test_empty_ls_colors_fails(tree, monkeypatch, capsys):
    _pair(tree)
    empty = _parser(tree, "empty", EMPTY)
    monkeypatch.setenv("DIRCOLORS_PARSERS", empty)

    assert palette.run(tree.repo) == 1
    assert (
        f"Shell palette: {empty} parsed {DIRCOLORS} into an empty LS_COLORS"
        in capsys.readouterr().err
    )


def test_required_parser_missing_fails(tree, monkeypatch, capsys):
    _pair(tree)
    monkeypatch.setenv("DIRCOLORS_PARSERS", "definitely-not-a-parser")
    monkeypatch.setenv("DIRCOLORS_PARSERS_REQUIRED", "1")

    assert palette.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert (
        "Shell palette: required dircolors parser missing:"
        " definitely-not-a-parser" in err
    )
    assert "Shell palette guard: FAILED" in err


def test_missing_parser_skips_without_required(tree, monkeypatch, capsys):
    _pair(tree)
    monkeypatch.setenv("DIRCOLORS_PARSERS", "definitely-not-a-parser")
    monkeypatch.delenv("DIRCOLORS_PARSERS_REQUIRED", raising=False)

    assert palette.run(tree.repo) == 0
    captured = capsys.readouterr()
    assert (
        "Shell palette: dircolors parser not found, skipping:"
        " definitely-not-a-parser" in captured.out
    )
    assert captured.err == ""


def test_every_parser_in_the_list_runs(tree, monkeypatch, capsys):
    _pair(tree)
    empty = _parser(tree, "empty", EMPTY)
    ok = _parser(tree, "ok", STUB)
    monkeypatch.setenv("DIRCOLORS_PARSERS", f"{ok}:{empty}")

    assert palette.run(tree.repo) == 1
    assert "into an empty LS_COLORS" in capsys.readouterr().err


def test_missing_source_file_fails(tree, stub, capsys):
    tree.write(THEME, CLEAN_THEME)

    assert palette.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert f"Shell palette: missing source file: {DIRCOLORS}" in err
    assert "Shell palette guard: FAILED" in err
