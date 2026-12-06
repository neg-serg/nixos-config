{
  lib,
  pkgs,
  config,
  ...
}:
let
  cfg = config.users.main or { };
  mainName = cfg.name or "neg";
  mainUid = cfg.uid or 1000;
  mainGroup =
    let
      g = cfg.group or null;
    in
    if g == null then mainName else g;
  mainGid = cfg.gid or 1000;
  mainDesc = cfg.description or "Neg";
  mainAuthorizedKeys = cfg.opensshAuthorizedKeys;
  mainHashedPasswordFile = cfg.hashedPasswordFile;
in
with rec {
  groupExists = grp: builtins.hasAttr grp config.users.groups;
  groupsIfExist = builtins.filter groupExists;
};
{
  options.users.main = {
    name = lib.mkOption {
      type = lib.types.str;
      default = "neg";
      description = "Primary (login) user name used across the system.";
      example = "alice";
    };
    uid = lib.mkOption {
      type = lib.types.int;
      default = 1000;
      description = "UID for the primary user.";
      example = 1000;
    };
    group = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Primary group name for the main user (defaults to users.main.name).";
      example = "alice";
    };
    gid = lib.mkOption {
      type = lib.types.int;
      default = 1000;
      description = "GID for the main user's primary group.";
      example = 1000;
    };
    description = lib.mkOption {
      type = lib.types.str;
      default = "Neg";
      description = "GECOS/real name for the primary user.";
      example = "Alice Example";
    };
    opensshAuthorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "ecdsa-sha2-nistp521 AAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlzdHA1MjEAAACFBAHRFaO8yklE9dLV3A1LelQv1NDRaI55NTjeE9fT8isESfa6gi4hjWBCNAgFE/H946S7dqUci97FpvPC0hm2+uHAiAACijKOqdlK22HW7AqGB1FtVgsqI8BMPFrj7YxM7yWxhpOksl1pbm3iLGiqljwyxiJa+P6MrK6RH/ykE8+/KcXS9w== serg.zorg@gmail.com"
      ];
      description = "Authorized SSH public keys for the primary user.";
    };
    hashedPasswordFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Path to file containing shadow-compatible password hash for the primary user. Prefer this over hashedPassword to avoid storing the hash in the Nix store. SOPS-managed path recommended.";
    };
  };

  config = {
    # Simplify group NSS lookup: remove systemd module + [success=merge].
    # The systemd NSS module can interfere early in boot (chicken-and-egg
    # with PID 1), causing getgrnam() to fail for static groups like
    # "netdev".  Static groups are served by files(5) only.
    # See also: https://github.com/bus1/dbus-broker/wiki/Policy#credentials
    system.nssDatabases.group = [ "files" ];

    users = {
      users.root.hashedPassword = lib.mkDefault "*"; # lock root account
      users.${mainName} = {
        isNormalUser = true;
        uid = mainUid;
        group = mainGroup;
        openssh.authorizedKeys.keys = mainAuthorizedKeys;
        hashedPasswordFile = lib.mkIf (mainHashedPasswordFile != null) mainHashedPasswordFile;
        description = mainDesc;
        extraGroups = groupsIfExist [
          "audio"
          "dialout"
          # No "docker": the rootful podman socket is gone (virt.nix), and
          # membership in that group is root by construction. The rootless
          # user socket needs no group.
          "greeter"
          "i2c"
          # "input" stays, deliberately: it is a session-wide keylog surface
          # (every process of this uid can read /dev/input/event*), but three
          # features need it and they all run as this user — kanata grabs the
          # physical keyboard (modules/hardware/input/default.nix), neru needs
          # writable /dev/uinput (modules/user/session/neru.nix), showmethekey
          # reads evdev (modules/user/nix-maid/apps/gui-apps.nix). Removing it
          # means moving those three to system units with
          # SupplementaryGroups=input first; do not drop the group on its own.
          "input"
          "libvirtd"
          "render"
          "networkmanager"
          "systemd-journal"
          "tss"
          "video"
          "wheel"
          "adbusers"
          "kvm"
        ];
      };
      defaultUserShell = pkgs.zsh; # Z shell
      groups.${mainGroup}.gid = mainGid;
      groups.netdev = {
        gid = 977;
      }; # Referenced by avahi-dbus.conf policy
      groups.sing-box = {
        gid = 976;
      }; # Referenced by sing-box-split-dns.conf policy
      users.sing-box = {
        isSystemUser = true;
        uid = 984;
        group = "sing-box";
        description = "sing-box proxy platform (dbus policy)";
      };
    };
  };
}
