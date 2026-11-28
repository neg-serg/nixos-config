# Memory policy of the host: KSM deduplication, zram, the swapfile service and
# the OOM policy service. The two `.sh` helpers are read relatively by
# `ksm.nix`/`swapfile.nix`, so they live next to their modules (and are skipped
# by importDir, which only walks `*.nix` and module subdirectories).
{ neg, ... }:
{
  imports = neg.importDir { dir = ./.; };
}
