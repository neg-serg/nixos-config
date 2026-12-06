"""`domain-map`: the README table and the modules/ tree agree in both directions."""

from __future__ import annotations

from devchecks.gates import domainmap

TABLE = """# Modules

## Domains

| Domain | Purpose |
| ------ | ------- |
| `cli`  | command line |
| `media` | audio and video |

## Something else

| `ignored` | not a domain row |
"""


def _domain(tree, name: str) -> None:
    tree.write(f"modules/{name}/default.nix", "{ }\n")


def test_matching_table_passes(tree, capsys):
    _domain(tree, "cli")
    _domain(tree, "media")
    tree.write("modules/README.md", TABLE)
    tree.commit()

    assert domainmap.run(tree.repo) == 0
    assert "Domain map guard: OK (2 domains)" in capsys.readouterr().out


def test_undocumented_domain_fails(tree, capsys):
    _domain(tree, "cli")
    _domain(tree, "media")
    _domain(tree, "servers")
    tree.write("modules/README.md", TABLE)
    tree.commit()

    assert domainmap.run(tree.repo) == 1
    assert "Domain without a README row: servers" in capsys.readouterr().err


def test_stale_row_fails(tree, capsys):
    _domain(tree, "cli")
    tree.write("modules/README.md", TABLE)
    tree.commit()

    assert domainmap.run(tree.repo) == 1
    assert (
        "README row without a domain directory: media"
        in capsys.readouterr().err
    )


def test_directory_without_default_nix_is_not_a_domain(tree, capsys):
    _domain(tree, "cli")
    tree.write("modules/media/notes.md", "no default.nix here\n")
    tree.write(
        "modules/README.md",
        TABLE.replace("| `media` | audio and video |\n", ""),
    )
    tree.commit()

    assert domainmap.run(tree.repo) == 0
    assert "OK (1 domains)" in capsys.readouterr().out


def test_missing_readme_fails(tree, capsys):
    _domain(tree, "cli")
    tree.commit()

    assert domainmap.run(tree.repo) == 1
    assert "modules/README.md is missing" in capsys.readouterr().err
