{
  neg,
  ...
}:
{
  # Parent/child composition is read-time (config.lib.neg.enabled), not a
  # flag rewrite: see lib/feature-requires.nix.
  imports = neg.importDir { dir = ./.; };
}
