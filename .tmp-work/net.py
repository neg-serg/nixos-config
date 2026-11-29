import pathlib

wf = pathlib.Path("/home/neg/src/nix/aurora/.github/workflows/self-hosted.yml")
s = wf.read_text()
old = """      # The examples below run first and three of them currently fail on a server whose locale is
      # not Russian — the search tab at 360, the server's "connecting" state, the picker ladder —
      # and the trailing `cargo test -p player` is what gives this step its exit status today.
      # Keep the order until the examples are fixed (docs/ci.md records the three).
"""
new = """      # The examples below run first and `headless_search` fails: at 360 units the search chip is
      # in the composed tree but its hit box is clipped (it answers from 380, see docs/ci.md).
      # The trailing `cargo test -p player` is what gives this step its exit status, so that one
      # red example does not fail the job. Keep the order until the strip fits a phone.
"""
assert old in s
wf.write_text(s.replace(old, new, 1))

d = pathlib.Path("/home/neg/src/nix/aurora/docs/ci.md")
t = d.read_text()
anchor = "## What cannot run here\n"
note = """### Known: the phone strip at 360

`headless_search` fails, and it is right to. At 360 units the strip draws six chips — the composed
tree carries `tab[0]`…`tab[5]` at 44, 86, 128, 170, 212 and 254 — but the last one answers a hit
only from 380: the search chip overhangs the strip's clip rect by a couple of units, so it is drawn
and not tappable. That is the phone problem the example guards, not a stale expectation.

The Android job's step keeps `cargo test -p player` last, so the failure does not redden every run;
the comment there says so. The two other examples that the same ordering was hiding
(`headless_server` looked for a Russian translation, `headless_back` walked the picker ladder with
`back` instead of `up`) are fixed.

"""
assert anchor in t
d.write_text(t.replace(anchor, note + anchor, 1))
print("patched")
