"""`syntax`: the ported check-all-syntax gate, section by section.

Each test builds its own checkout through the `tree` fixture, so nothing here
depends on the real repository. Tools that are genuinely absent are skipped
instead of failing.
"""

from __future__ import annotations

import shutil

import pytest

from devchecks.gates import syntax


def _needs(tool: str):
    return pytest.mark.skipif(
        shutil.which(tool) is None, reason=f"{tool} is not installed"
    )


needs_luajit = _needs("luajit")
needs_node = _needs("node")
needs_jq = _needs("jq")
needs_osh = _needs("osh")
needs_toml = pytest.mark.skipif(
    syntax._toml_parser() is None, reason="no TOML reader available"
)


@needs_luajit
@needs_node
@needs_jq
@needs_osh
def test_clean_tree_passes(tree, capsys):
    tree.write("scene.lua", "local x = 1\nreturn x\n")
    tree.write("logic.luau", "return 1\n")
    tree.write("host.js", "const x = 1;\n")
    tree.write("data.json", '{"a": 1}\n')
    tree.write("data.jsonc", '// head\n{\n  // nested\n  "a": 1\n}\n')
    tree.write("config.toml", "a = 1\n")
    tree.write("style.css", "a { color: red; }\n")
    tree.write("scripts/run.sh", "#!/bin/sh\necho ok\n")
    tree.commit()

    assert syntax.run(tree.repo) == 0
    out = capsys.readouterr().out
    headers = [
        "Checking Lua syntax...",
        "Checked 2 Lua file(s)",
        "Checking JavaScript syntax...",
        "Checked 1 JavaScript file(s)",
        "Checking JSON syntax...",
        "Checked 1 JSON file(s)",
        "Checking JSONC syntax...",
        "Checked 1 JSONC file(s)",
        "Checking TOML syntax...",
        "Checked 1 TOML file(s)",
        "Checking CSS brace balance...",
        "Checked 1 CSS file(s)",
        "Checking Shell syntax (osh)...",
        "Checked 1 shell script(s) with osh -n",
    ]
    positions = [out.index(line) for line in headers]
    assert positions == sorted(positions)
    assert out.endswith("\nAll syntax checks passed!\n")


@needs_luajit
def test_broken_lua_is_named(tree, capsys):
    tree.write("bad.lua", "local x =\nfunction (\n")
    tree.commit()

    assert syntax.run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "ERROR: bad.lua" in out
    assert "luajit: bad.lua" in out
    assert "FAILED: syntax errors found (see above)" in out


@needs_node
def test_broken_javascript_is_named(tree, capsys):
    tree.write("host.js", "const = ;\n")
    tree.commit()

    assert syntax.run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "ERROR: host.js" in out
    assert "SyntaxError" in out


@needs_node
def test_js_pragma_line_is_stripped(tree, capsys):
    tree.write("qml.js", ".pragma library\nfunction f() { return 1; }\n")
    tree.commit()

    assert syntax.run(tree.repo) == 0
    assert "Checked 1 JavaScript file(s)" in capsys.readouterr().out


@needs_node
def test_js_esm_is_checked_as_module(tree, capsys):
    tree.write("host.js", "export function f() { return 1; }\n")
    tree.commit()

    assert syntax.run(tree.repo) == 0
    assert "Checked 1 JavaScript file(s)" in capsys.readouterr().out


@needs_jq
def test_broken_json_is_named(tree, capsys):
    tree.write("bad.json", "{bad}\n")
    tree.commit()

    assert syntax.run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "ERROR: bad.json" in out
    assert "jq: parse error" in out


@needs_jq
def test_jsonc_comments_are_stripped(tree, capsys):
    tree.write(
        "ok.jsonc",
        '// head\n{\n  /* block\n   */\n  "a": 1\n}\n',
    )
    tree.commit()

    assert syntax.run(tree.repo) == 0
    assert "Checked 1 JSONC file(s)" in capsys.readouterr().out


@needs_jq
def test_broken_jsonc_is_named(tree, capsys):
    tree.write("bad.jsonc", '// head\n{"a": }\n')
    tree.commit()

    assert syntax.run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "ERROR: bad.jsonc" in out


@needs_toml
def test_broken_toml_is_named(tree, capsys):
    tree.write("bad.toml", "a = 1\na = 2\n")
    tree.commit()

    assert syntax.run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "ERROR: bad.toml" in out


def test_broken_css_is_named(tree, capsys):
    tree.write("bad.css", "a { color: red;\n")
    tree.commit()

    assert syntax.run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "ERROR: bad.css" in out
    assert "Unbalanced braces: 1 open vs 0 close" in out


@needs_luajit
def test_deleted_but_tracked_file_is_not_parsed(tree, capsys):
    tree.write("dead.lua", "local x =\n")
    tree.commit()
    (tree.root / "dead.lua").unlink()

    assert syntax.run(tree.repo) == 0
    out = capsys.readouterr().out
    assert "Checked 0 Lua file(s)" in out
    assert "ERROR" not in out


def test_missing_tool_warns_and_skips(tree, capsys, monkeypatch, tmp_path):
    # Only what the gate itself needs beside the parsers: git for file
    # discovery and python3 for the in-process sections. luajit, node, jq
    # and osh are absent, and the broken Lua file would fail if parsed.
    tree.write("bad.lua", "local x =\n")
    tree.commit()
    bindir = tmp_path / "bin"
    bindir.mkdir()
    for tool in ("git", "python3"):
        found = shutil.which(tool)
        if found is not None:
            (bindir / tool).symlink_to(found)
    monkeypatch.setenv("PATH", str(bindir))

    assert syntax.run(tree.repo) == 0
    captured = capsys.readouterr()
    assert "WARNING: luajit not found" in captured.err
    assert "WARNING: node not found" in captured.err
    assert "WARNING: jq not found" in captured.err
    assert "WARNING: osh not found; skipping shell syntax check" in (
        captured.err
    )
    assert "Checked 0 Lua file(s)" not in captured.out
    assert "All syntax checks passed!" in captured.out


@needs_osh
def test_shell_corpus_is_selected_by_shebang(tree, capsys):
    tree.write("bin/launcher", "#!/usr/bin/env bash\nset -eu\necho hi\n")
    tree.write("scripts/plain.sh", "echo no shebang\n")
    tree.write("scripts/notes.txt", "plain text\n")
    tree.commit()

    assert syntax.run(tree.repo) == 0
    out = capsys.readouterr().out
    assert "Checked 1 shell script(s) with osh -n" in out


@needs_osh
def test_broken_shell_script_is_named(tree, capsys):
    tree.write("bin/broken", "#!/usr/bin/env bash\nif\n")
    tree.commit()

    assert syntax.run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "ERROR: bin/broken" in out
    assert "Unexpected EOF" in out
