"""`hyprland-vars`: `$name` in `*.conf` must be defined or be a known builtin."""

from __future__ import annotations

import pytest

from devchecks.gates.hyprland import run

CONF = "files/gui/hypr/hyprland.conf"


def _conf(tree, body: str, rel: str = CONF):
    tree.write(rel, body)


def test_defined_variable_passes(tree, capsys):
    _conf(tree, "$mod = SUPER\nbind = $mod, Q, killactive\n")

    assert run(tree.repo) == 0
    out = capsys.readouterr().out
    assert "Checking Hyprland variable definitions..." in out
    assert "Hyprland variable check complete!" in out


def test_undefined_variable_fails(tree, capsys):
    _conf(tree, "bind = $undefined, Q, killactive\n")

    assert run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "WARNING: Variable $undefined used but not defined" in out
    assert "\n\nFound 1 undefined variable(s)" in out


def test_each_undefined_variable_is_counted(tree, capsys):
    _conf(tree, "bind = $one, Q, exec, $two\n")

    assert run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "WARNING: Variable $one used but not defined" in out
    assert "WARNING: Variable $two used but not defined" in out
    assert "Found 2 undefined variable(s)" in out


def test_definition_in_another_file_counts(tree, capsys):
    _conf(tree, "$accent = rgba(00000000)\n", "files/gui/hypr/colors.conf")
    _conf(tree, "border_col = $accent\n")

    assert run(tree.repo) == 0
    assert "Hyprland variable check complete!" in capsys.readouterr().out


def test_unused_definition_passes(tree, capsys):
    _conf(tree, "$mod = SUPER\n")

    assert run(tree.repo) == 0
    assert "Hyprland variable check complete!" in capsys.readouterr().out


@pytest.mark.parametrize(
    "var",
    ["$HOME", "$USER", "$XDG_RUNTIME_DIR", "$HYPRLAND_INSTANCE_SIGNATURE"],
)
def test_environment_prefixes_are_skipped(tree, capsys, var):
    _conf(tree, f"exec-once = notify-send {var}\n")

    assert run(tree.repo) == 0
    assert "WARNING" not in capsys.readouterr().out


@pytest.mark.parametrize(
    "var",
    ["$mainMod", "$S", "$M", "$A", "$C", "$SM", "$SA", "$SC", "$SAM"],
)
def test_hyprland_modifiers_are_skipped(tree, var):
    _conf(tree, f"bind = {var}, Q, killactive\n")

    assert run(tree.repo) == 0


@pytest.mark.parametrize("var", ["$TIME", "$LAYOUT", "$FAIL", "$ATTEMPTS"])
def test_hyprlock_builtins_are_skipped(tree, var):
    _conf(tree, f"label = text = {var}\n")

    assert run(tree.repo) == 0


@pytest.mark.parametrize("var", ["$wallbash_pill", "$wallbash_2"])
def test_wallbash_prefix_is_skipped(tree, var):
    _conf(tree, f"border_color = {var}\n")

    assert run(tree.repo) == 0


@pytest.mark.parametrize(
    "var",
    [
        "$col_border_active_base",
        "$LAYOUT_PATH",
        "$resolve",
        "$WEATHER_LOCATION",
    ],
)
def test_hyde_template_variables_are_skipped(tree, var):
    _conf(tree, f"text = {var}\n")

    assert run(tree.repo) == 0


def test_os_release_variable_is_skipped(tree):
    _conf(tree, "cmd = echo ${PRETTY_NAME:-$NAME}\n")

    assert run(tree.repo) == 0


def test_lua_files_are_not_scanned(tree, capsys):
    tree.write(
        "files/gui/hypr/hyprland.lua",
        "hl.exec_cmd('notify-send $undefined')\n",
    )

    assert run(tree.repo) == 0
    assert "Hyprland variable check complete!" in capsys.readouterr().out


def test_nested_conf_files_are_scanned(tree, capsys):
    _conf(tree, "bind = $typo, Q, killactive\n", "files/gui/hypr/sub/x.conf")

    assert run(tree.repo) == 1
    assert "WARNING: Variable $typo used but not defined" in (
        capsys.readouterr().out
    )


def test_definition_must_start_the_line(tree, capsys):
    _conf(tree, "  $x = 1\nbind = $x, Q, killactive\n")

    assert run(tree.repo) == 1
    assert "WARNING: Variable $x used but not defined" in (
        capsys.readouterr().out
    )


def test_missing_directory_is_not_a_failure(tree, capsys):
    tree.write("README.md", "no desktop layer here\n")

    assert run(tree.repo) == 0
    out = capsys.readouterr().out
    assert "Hyprland config directory not found:" in out
    assert "files/gui/hypr" in out


def test_no_conf_files_passes(tree, capsys):
    tree.write("files/gui/hypr/notes.md", "not a config\n")

    assert run(tree.repo) == 0
    assert "Hyprland variable check complete!" in capsys.readouterr().out
