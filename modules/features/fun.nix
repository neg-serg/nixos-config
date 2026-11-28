# Fun extras — art collections, terminal toys and emulator package lists.
{ mkBool, ... }:
{
  options.features.fun = {
    enable = mkBool "enable fun extras (art collections, etc.)" true;
  };
}
