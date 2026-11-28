# Secrets tooling — gates `modules/secrets/pass/`.
{ mkBool, ... }:
{
  options.features.secrets = {
    enable = mkBool "enable secrets tooling (pass)" true;
  };
}
