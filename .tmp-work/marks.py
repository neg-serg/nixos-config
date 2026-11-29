import pathlib

p = pathlib.Path("/home/neg/src/nix/aurora/mobile/examples/headless_back.rs")
s = p.read_text()
old = """    let mut model = Model::new();
    model.scratch.marks.insert(0);
    let step = model.back().expect("marks are a step");
"""
new = """    let mut model = Model::new();
    // `begin` names the list and its revision; a bare `insert` leaves the marks ownerless, and an
    // ownerless selection is not a step (the same rule that keeps a picker's marks from outliving
    // its level).
    model.scratch.marks.begin(Pane::Playlist, 0);
    model.scratch.marks.insert(0);
    let step = model.back().expect("marks are a step");
"""
assert old in s
p.write_text(s.replace(old, new, 1))
print("marks patched")
