# Host filesystem layout, kept out of modules/system/filesystems.nix so the
# module tree stays host-agnostic.
{ config, ... }:
let
  mainUser = config.lib.neg.mainUser;
  # Plain "/home/<name>": this module feeds the users/filesystems fixpoint, so
  # config.lib.neg.homeDir (which dereferences users.users.<name>.home) recurses.
  homeDir = "/home/${mainUser}";

  # The gamez data directories are bind-mounted into the home tree with one
  # shared option set; only the dataset subdirectory differs.
  gamezBind = dataset: {
    device = "/gamez/main/${dataset}";
    fsType = "none";
    options = [
      "bind"
      "nofail"
      "x-systemd.automount"
      # Wait for the real gamez/main mount before binding; otherwise the
      # bind pins the empty dir on tank/nixos and Steam loses its library.
      "x-systemd.requires-mounts-for=/gamez/main"
      "x-systemd.after=zfs-import-gamez.service"
    ];
  };
in
{
  fileSystems = {
    "/" = {
      device = "tank/nixos";
      fsType = "zfs";
      options = [
        "rw"
        "noatime"
      ];
    };
    "/nix/store" = {
      device = "tank/store";
      fsType = "zfs";
      options = [
        "noatime"
      ];
    };
    "/boot" = {
      device = "/dev/disk/by-uuid/3D2F-1F3A";
      fsType = "vfat";
      # vfat needs no journal recovery; skipping fsck also drops the blockdev
      # wait before the first ProtectSystem mount of /boot (~0.6 s of boot).
      noCheck = true;
      options = [
        "x-systemd.automount"
        "nofail"
        "fmask=0177"
        "dmask=0077"
      ];
    };

    "${homeDir}/.local/share/Steam/userdata" = gamezBind "userdata_steam";
    "${homeDir}/.local/share/wineprefixes" = gamezBind "wineprefixes";
    "${homeDir}/.cache/winetricks" = gamezBind "winetricks_cache";
    "${homeDir}/.local/share/Steam/steamapps" = gamezBind "steamapps";
  };

  # ZFS TRIM runs via services.zfs.trim and autotrim; fstrim skips ZFS and vfat.
  services.fstrim.enable = false;
}
