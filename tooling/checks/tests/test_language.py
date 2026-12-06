"""`markdown-language`: English-only docs, with the glyph allowlist and opt-out."""

from __future__ import annotations

from devchecks.gates import language


def test_english_markdown_passes(tree, capsys):
    tree.write("README.md", "# Title\n\nEnglish prose only.\n")
    tree.commit()

    assert language.run(tree.repo) == 0
    assert "Markdown language policy: OK" in capsys.readouterr().out


def test_cyrillic_prose_fails(tree, capsys):
    tree.write("notes.md", "# Title\n\nПривет, мир\n")
    tree.commit()

    assert language.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert (
        "Markdown language policy violation: Cyrillic found in notes.md" in err
    )
    assert "3:Привет, мир" in err
    assert "FAILED" in err


def test_cjk_is_named_chinese(tree, capsys):
    tree.write("notes.md", "# Title\n\n你好世界\n")
    tree.commit()

    assert language.run(tree.repo) == 1
    assert "Chinese found in notes.md" in capsys.readouterr().err


def test_glyph_example_file_is_allowlisted(tree, capsys):
    tree.write(".agent/upstream-fix/verification.md", "# Keys\n\n| я | z |\n")
    tree.commit()

    assert language.run(tree.repo) == 0
    assert "Markdown language policy: OK" in capsys.readouterr().out


def test_opt_out_env_var(tree, capsys, monkeypatch):
    tree.write("notes.md", "Привет\n")
    tree.commit()
    monkeypatch.setenv("SKIP_MARKDOWN_CHECK", "1")

    assert language.run(tree.repo) == 0
    assert capsys.readouterr().out == ""


def test_symlinked_markdown_is_skipped(tree, capsys):
    tree.write("real.md", "# Title\n")
    tree.link("alias.md", "real.md")
    tree.commit()

    assert language.run(tree.repo) == 0


def test_non_git_tree_is_skipped(plain, capsys):
    from devchecks.repo import Repo

    (plain / "notes.md").write_text("Привет\n", encoding="utf-8")

    assert language.run(Repo(plain)) == 0
    assert "not a git work tree, skipping" in capsys.readouterr().err
