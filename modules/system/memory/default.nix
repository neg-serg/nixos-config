# Memory policy of the host: zram, the swapfile service and the OOM policy
# service. The `swapfile-ensure.sh` helper is read relatively by `swapfile.nix`,
# so it lives next to its module (and is skipped by importDir, which only walks
# `*.nix` and module subdirectories).
{ neg, ... }:
{
  imports = neg.importDir { dir = ./.; };
}
