# Shared `pass` with its extension set.
#
# Why this file exists: two modules put `pass` into environment.systemPackages —
# secrets/pass (the CLI with import/OTP/tomb/update) and nix-maid's mail module
# (the OTP extension for mbsync). Two different `pass.withExtensions` calls
# evaluate to two derivations with the same name, and buildEnv keeps only one
# bin/pass, dropping the other's extension directory with a "colliding subpath"
# warning. The winner is decided by list order, not by intent: measured on
# trantor 2026-12-05, mail's OTP-only env won and `pass import` was gone from the
# profile even though its `pimport` binary was still there. One expression, one
# derivation, no collision.
{ pkgs }:
pkgs.pass.withExtensions (
  ext: with ext; [
    pass-import # `pass import` from other password managers
    pass-otp # `pass otp` TOTP codes
    pass-tomb # `pass tomb` LUKS-backed vaults
    pass-update # `pass update` re-encrypt to new recipients
  ]
)
