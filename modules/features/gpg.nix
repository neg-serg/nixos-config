{ mkBool, ... }:
{
  options.features.gpg.enable = mkBool "enable GPG and gpg-agent (creates ~/.gnupg)" true;
}
