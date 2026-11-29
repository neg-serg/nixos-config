#!/usr/bin/env bash
set -euo pipefail
cd /home/neg/src/nix/aurora
probe=mobile/examples/_probe_w.rs
trap 'rm -f "$probe"' EXIT
cat > "$probe" << 'RS'
use player::model::{Hit, Pane};
use ui::text::Fonts;
#[path = "support/mod.rs"]
mod support;
fn main() {
    let mut session = support::session();
    let mut fonts = Fonts::new();
    for w in [320u32, 340, 360, 380, 400, 420, 480, 560, 800] {
        support::frame_at(&mut session, &mut fonts, [w, 640]);
        let search = (0..640).step_by(4).any(|y| {
            (0..w).step_by(4).any(|x| matches!(session.hit(x as f32, y as f32), Some(Hit::Tab(Pane::Search))))
        });
        let mut chips = 0;
        for i in 0..8 {
            if session.hit(44.0 + 42.0 * i as f32 + 4.0, 20.0).is_some() { chips += 1; }
        }
        println!("w={w}: search_hit={search} chips_at_rest={chips}");
    }
}
RS
nix develop . --command bash -c 'cargo run -q -p mobile --example _probe_w' 2>&1 | rg "search_hit"
