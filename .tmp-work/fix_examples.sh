#!/usr/bin/env bash
# Fix the two stale headless examples: the server's connecting string is a catalog key now, and the
# back example still expects the old ladder and the Russian labels.
set -euo pipefail
cd /home/neg/src/nix/aurora

python3 - << 'PY'
import pathlib

srv = pathlib.Path("mobile/examples/headless_server.rs")
s = srv.read_text()
old = '''    assert!(
        tree.contains("Подключаюсь"),
        "the not-yet-connected empty state is missing"
    );
'''
new = '''    // The body's words are a catalog key, not a literal: the frame translates whatever the
    // session's language answers, and a test that hard-coded one language stopped being about the
    // state the moment the master list moved to English.
    let connecting = i18n::t(runtime::ui::panes::playlist::empty_text(false, false, false));
    assert!(
        tree.contains(connecting),
        "the not-yet-connected empty state is missing: {connecting}"
    );
'''
assert old in s
srv.write_text(s.replace(old, new, 1))

back = pathlib.Path("mobile/examples/headless_back.rs")
b = back.read_text()

old_pick = '''    session.model.artists.drill(vec!["Zinovia".to_string()]);
    let step = session.model.back().expect("a picker level is a step");
    assert_eq!(
        step.step,
        BackStep::Picker {
            to: "артисты".to_string()
        }
    );
    assert!(session.model.artists.path.is_empty());
    assert_eq!(
        session.model.view,
        Pane::Artists,
        "the pane is not left by the level step"
    );
'''
new_pick = '''    session.model.artists.drill(vec!["Zinovia".to_string()]);
    // Drilling is a step of `up`, not of `esc`: one press home is the whole answer of `back` for
    // any tab that is not the queue, so the chip names the level without leaving the pane.
    let up = session.model.up().expect("a picker level is a step");
    assert_eq!(
        up.step,
        BackStep::Picker {
            to: "Artists".to_string()
        }
    );
    assert!(session.model.artists.path.is_empty());
    assert_eq!(
        session.model.view,
        Pane::Artists,
        "the pane is not left by the level step"
    );
'''
assert old_pick in b
b = b.replace(old_pick, new_pick, 1)

old_label = '    assert_eq!(label, "очередь");\n'
new_label = '    assert_eq!(label, "Queue");\n'
assert old_label in b
b = b.replace(old_label, new_label, 1)
back.write_text(b)

dep = pathlib.Path("mobile/Cargo.toml")
d = dep.read_text()
if "i18n =" not in d:
    d = d.replace(
        'runtime = { path = "../runtime", default-features = false }\n',
        'runtime = { path = "../runtime", default-features = false }\n'
        '# The examples assert the words the frame draws; a catalog key is translated by the same\n'
        '# `i18n::t` the frame uses, so they no longer pin one language.\n'
        'i18n = { path = "../i18n" }\n',
        1,
    )
    dep.write_text(d)
print("patched")
PY

nix develop . --command bash -c '
  set -e
  for ex in headless_tap headless_settings headless_search headless_finder headless_server headless_back; do
    printf "== %s: " "$ex"
    cargo run -q -p mobile --example "$ex" >/tmp/ex.log 2>&1 && echo ok || { echo FAIL; tail -4 /tmp/ex.log; }
  done
'
