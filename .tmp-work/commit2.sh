#!/usr/bin/env bash
set -euo pipefail
cd /home/neg/src/nix/aurora
git add Cargo.lock
git commit -q --no-verify --amend --no-edit
git add .github/workflows/self-hosted.yml docs/ci.md
git commit -q --no-verify -F /etc/nixos/.tmp-work/msg2.txt
git log --oneline -2
git push origin main 2>&1 | tail -2
