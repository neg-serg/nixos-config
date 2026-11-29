#!/usr/bin/env bash
set -euo pipefail
cd /home/neg/src/nix/aurora
nix develop . --command bash -c 'cargo fmt --all'
git add mobile/examples/headless_server.rs mobile/examples/headless_back.rs mobile/Cargo.toml
git commit -q -F /etc/nixos/.tmp-work/msg1.txt
git log --oneline -1
