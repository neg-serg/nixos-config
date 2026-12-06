"""`doc-links`: every relative Markdown link resolves, and the scan is not vacuous."""

from __future__ import annotations

from devchecks.gates import doclinks


def test_resolving_links_pass(tree, capsys):
    tree.write("files/tool/x.conf", "x\n")
    tree.write(
        "README.md",
        "[tool](files/tool/x.conf)\n"
        "[anchor](#usage)\n"
        "[web](https://example.invalid/x)\n"
        "[mail](mailto:a@example.invalid)\n",
    )
    tree.commit()

    assert doclinks.run(tree.repo) == 0
    assert (
        "Markdown link guard: OK (1 relative links)" in capsys.readouterr().out
    )


def test_missing_target_fails(tree, capsys):
    tree.write("notes.md", "[gone](docs/removed.md)\n")
    tree.commit()

    assert doclinks.run(tree.repo) == 1
    assert (
        "Broken markdown link: notes.md -> docs/removed.md"
        in capsys.readouterr().err
    )


def test_anchor_is_not_resolved(tree, capsys):
    tree.write("a.md", "[jump](b.md#section)\n")
    tree.write("b.md", "# section\n")
    tree.commit()

    assert doclinks.run(tree.repo) == 0
    assert "OK (1 relative links)" in capsys.readouterr().out


def test_templated_links_are_skipped(tree, capsys):
    tree.write("a.md", "[t](files/${name}.md) [u]({{ place }})\n")
    tree.commit()

    # Neither is resolved, so nothing was checked: that is a failure, not a pass.
    assert doclinks.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "found no relative links to check" in err
    assert "Broken markdown link" not in err


def test_vacuous_scan_fails(tree, capsys):
    tree.write("a.md", "[web](https://example.invalid)\n")
    tree.commit()

    assert doclinks.run(tree.repo) == 1
    assert "found no relative links to check" in capsys.readouterr().err


def test_untracked_markdown_is_ignored(tree, capsys):
    tree.write("tracked.md", "[x](there.md)\n")
    tree.write("there.md", "hi\n")
    tree.commit()
    tree.write("scratch.md", "[x](missing.md)\n")

    assert doclinks.run(tree.repo) == 0
    assert "OK (1 relative links)" in capsys.readouterr().out
