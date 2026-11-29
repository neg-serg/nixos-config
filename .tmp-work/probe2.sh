#!/usr/bin/env bash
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
        let mut maxn: i32 = -1;
        let mut rows = 0;
        for line in tree.lines().filter(|l| l.contains("tabs.tab[")) {
            rows += 1;
            if let Some(i) = line.find("tabs.tab[") {
                let rest = &line[i + 9..];
                let n: String = rest.chars().take_while(|c| c.is_ascii_digit()).collect();
                if let Ok(v) = n.parse::<i32>() { maxn = maxn.max(v); }
            }
        }
        println!("{w}x{h}: tab lines={rows} max_tab_index={maxn}");
    }
}
RS
nix develop . --command bash -c 'cargo run -q -p mobile --example _probe_tree' 2>&1 | rg "tab lines"
