#!/usr/bin/env bash
# Throwaway: count the strip's tab nodes in the composed tree at 360 and 800.
set -euo pipefail
cd /home/neg/src/nix/aurora
probe=mobile/examples/_probe_tree.rs
trap 'rm -f "$probe"' EXIT

cat > "$probe" << 'RS'
use ui::text::Fonts;

#[path = "support/mod.rs"]
mod support;

fn main() {
    let mut session = support::session();
    let mut fonts = Fonts::new();
    for (w, h) in [(360u32, 640u32), (800u32, 600u32)] {
        support::frame_at(&mut session, &mut fonts, [w, h]);
        let tree = ui::frame::dump();
        let tabs: Vec<String> = tree
            .lines()
            .filter(|l| l.contains("tab["))
            .map(|l| l.trim().to_string())
            .collect();
        println!("{w}x{h}: {} tab line(s)", tabs.len());
        for line in tabs.iter().take(14) {
            println!("  {line}");
        }
    }
}
RS

nix develop . --command bash -c 'cargo run -q -p mobile --example _probe_tree' 2>&1 | tail -24
