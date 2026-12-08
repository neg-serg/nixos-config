"""`guards`: the Nix anti-pattern table and the structural rules."""

from __future__ import annotations

import textwrap

from devchecks.gates import guards


def test_clean_tree_passes(tree, capsys):
    tree.write("modules/fine.nix", "{ config, lib, pkgs, ... }: { }\n")
    tree.commit()

    assert guards.run(tree.repo) == 0
    assert capsys.readouterr().out == ""


def test_with_pkgs_list(tree, capsys):
    tree.write(
        "modules/bad.nix", "{ pkgs, ... }: { pkgs = with pkgs; [ ]; }\n"
    )
    tree.commit()

    assert guards.run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "use explicit pkgs.* items" in out
    assert "modules/bad.nix:1:" in out


def test_with_lib(tree, capsys):
    tree.write("modules/bad.nix", "with lib; { }\n")
    tree.commit()

    assert guards.run(tree.repo) == 1
    assert "drop the bare `with lib;`" in capsys.readouterr().out


def test_namespace_filter_exempts_lib(tree, capsys):
    tree.write("modules/ok.nix", "{ lib, ... }: with lib; { }\n")
    tree.write(
        "modules/bad.nix",
        "{ pkgs, ... }: with pkgs.python3Packages; { }\n",
    )
    tree.commit()

    assert guards.run(tree.repo) == 1
    out = capsys.readouterr().out
    assert "avoid 'with pkgs.<ns>'" in out
    assert "modules/bad.nix:1:" in out
    assert "modules/ok.nix" not in out


def test_execstart_mkdir(tree, capsys):
    tree.write(
        "modules/w.nix",
        textwrap.dedent(
            # fmt: off
            """
            { pkgs, ... }:
            {
              systemd.services.thing = {
                serviceConfig = {
                  ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p /run/thing";
                };
              };
            }
            """
            # fmt: on
        ),
    )
    tree.commit()

    assert guards.run(tree.repo) == 1
    assert "with mkdir/touch/rm" in capsys.readouterr().out


def test_execstart_direct_binary_is_gated(tree, capsys, monkeypatch):
    tree.write(
        "modules/w.nix",
        "{ pkgs, ... }: { systemd.services.t.serviceConfig.ExecStart = "
        '"${pkgs.hello}/bin/hello"; }\n',
    )
    tree.commit()

    monkeypatch.delenv("EXECSTART_GUARD", raising=False)
    assert guards.run(tree.repo) == 0

    monkeypatch.setenv("EXECSTART_GUARD", "1")
    assert guards.run(tree.repo) == 1
    assert "direct ${pkgs.*}/bin path" in capsys.readouterr().out


def test_restart_preset_user_and_system(tree, capsys):
    tree.write(
        "modules/u.nix",
        textwrap.dedent(
            # fmt: off
            """
            { ... }:
            {
              systemd.user.services.agent = {
                serviceConfig = {
                  Restart = "on-failure";
                  RestartSec = 5;
                };
              };
            }
            """
            # fmt: on
        ),
    )
    tree.commit()

    assert guards.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "hand-rolled restart policy in systemd.user.services" in err
    assert 'Restart = "on-failure";' in err


def test_restart_outside_services_block_is_ignored(tree, capsys):
    tree.write(
        "modules/u.nix",
        '{ ... }: { services.thing = { Restart = "on-failure"; }; }\n',
    )
    tree.commit()

    assert guards.run(tree.repo) == 0


def test_dsh_plugin_source_kind(tree, capsys):
    tree.write(
        "modules/user/nix-maid/apps/thing/plugin.js",
        "const m = { source: { kind: 'plugin', plugin: 'thing' } };\n",
    )
    tree.commit()

    assert guards.run(tree.repo) == 1
    assert "retired dsh message source kind" in capsys.readouterr().err


def test_dsh_plugin_namespaced_kind_passes(tree, capsys):
    tree.write(
        "modules/user/nix-maid/apps/thing/plugin.js",
        "const m = { source: { kind: 'plugin:thing' } };\n",
    )
    tree.commit()

    assert guards.run(tree.repo) == 0


def test_manifest_version_literal(tree, capsys):
    tree.write("overlays/genlc/Cargo.toml", "[package]\nname = 'genlc'\n")
    tree.write(
        "overlays/genlc/default.nix",
        '{ lib, ... }:\n{\n  version = "0.2.0";\n}\n',
    )
    tree.commit()

    assert guards.run(tree.repo) == 1
    assert "literal version next to Cargo.toml" in capsys.readouterr().err


def test_manifest_version_from_input_passes(tree, capsys):
    tree.write("overlays/genlc/Cargo.toml", "[package]\nname = 'genlc'\n")
    tree.write(
        "overlays/genlc/default.nix",
        "{ lib, ... }:\n{\n"
        "  version = (lib.importTOML ./Cargo.toml).package.version;\n"
        "}\n",
    )
    tree.commit()

    assert guards.run(tree.repo) == 0


def test_raw_timer_is_rejected(tree, capsys):
    tree.write(
        "modules/t.nix",
        textwrap.dedent(
            # fmt: off
            """
            { ... }:
            {
              systemd.user.timers.daily = {
                timerConfig.OnCalendar = "daily";
              };
            }
            """
            # fmt: on
        ),
    )
    tree.commit()

    assert guards.run(tree.repo) == 1
    err = capsys.readouterr().err
    assert "hand-rolled systemd timer" in err
    assert "modules/t.nix:4:" in err


def test_timer_disable_is_not_a_definition(tree, capsys):
    tree.write(
        "modules/t.nix",
        "{ lib, ... }: { systemd.timers.upstream.enable = lib.mkForce false; }\n",
    )
    tree.commit()

    assert guards.run(tree.repo) == 0


def test_rule_names_cover_both_kinds():
    names = guards.rule_names()
    assert "with-lib" in names
    assert "restart-preset" in names
    assert "timer-constructor" in names
    assert "manifest-version" in names
    assert len(names) == len(set(names))
