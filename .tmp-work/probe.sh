#!/usr/bin/env bash
# Write a throwaway example that maps the tab strip's hit boxes at 360 and at 800, run it, remove it.
set -euo pipefail
cd /home/neg/src/nix/aurora
probe=mobile/examples/_probe_tabs.rs
trap 'rm -f "$probe"' EXIT

cat > "$probe" << 'RS'
use player::model::{Hit, Pane};
use ui::text::Fonts;

#[path = "support/mod.rs"]
mod support;

fn main() {
    let mut session = support::session();
    let tabs: Vec<String> = session.tabs.iter().map(|t| format!("{:?}", t.pane)).collect();
    println!("tabs: {tabs:?}");
    let mut fonts = Fonts::new();
    for (w, h) in [(360u32, 640u32), (800u32, 600u32)] {
        support::frame_at(&mut session, &mut fonts, [w, h]);
        let mut seen: Vec<(String, u32, u32)> = Vec::new();
        for y in (0..h).step_by(6) {
            for x in (0..w).step_by(6) {
                if let Some(Hit::Tab(pane)) = session.hit(x as f32, y as f32) {
                    let name = format!("{pane:?}");
                    if !seen.iter().any(|s| s.0 == name) {
                        seen.push((name, x, y));
                    }
                }
            }
        }
        println!("{w}x{h}: {seen:?}");
    }
}
RS

nix develop . --command bash -c 'cargo run -q -p mobile --example _probe_tabs' 2>&1 | tail -8
