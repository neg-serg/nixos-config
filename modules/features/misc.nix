# Cross-cutting flags with no domain directory of their own.
#
# Every flag owned by a domain is declared in that domain's file (`text.nix`,
# `llm.nix`, `secrets.nix`, `fun.nix`, …). What remains here is consumed by the
# nix-maid user layer — the GPG agent and the Trash cleanup service — and has no
# domain to live in.
{ mkBool, ... }:
{
  options.features = {
    # GPG stack (gpg, gpg-agent, pinentry)
    gpg.enable = mkBool "enable GPG and gpg-agent (creates ~/.gnupg)" true;

    # Freedesktop Trash: entries older than 30 days go away on their own.
    trashCleanup.enable = mkBool "auto-empty Trash entries older than 30 days" true;
  };
}
